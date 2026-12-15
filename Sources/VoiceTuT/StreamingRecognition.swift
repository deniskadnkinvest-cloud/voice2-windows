import AVFoundation
import Darwin
import Foundation
import OSLog

/// One local TinyASR process per recording. The audio thread only copies and enqueues samples.
final class StreamingRecognition: @unchecked Sendable {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let inputQueue = DispatchQueue(label: "com.voicetut.recognition.input", qos: .userInitiated)
    private let pendingChunks = DispatchSemaphore(value: 64)
    private let inputLock = NSLock()
    private var acceptingInput = true
    private var failure: Failure?

    private enum Failure: String {
        case inputBacklog = "live audio buffer full"
        case pipeWrite = "audio pipe write failed"
        case unreadableAudio = "could not feed saved audio"
        case timeout = "worker timed out"
        case cancelled = "cancelled"
    }

    private static let diagnostics = Logger(subsystem: "com.voicetut.local", category: "dictation")
    private var inputClosed = false
    private let result = AsyncStream<String?>.makeStream(bufferingPolicy: .bufferingOldest(1))

    private struct Runtime {
        let executable: URL
        let models: URL

        var modelArguments: [String] {
            ["en-ru-uk.tzf", "silero_vad.onnx"].map { models.appendingPathComponent($0).path }
        }

        var isAvailable: Bool {
            FileManager.default.isExecutableFile(atPath: executable.path)
                && modelArguments.allSatisfy { FileManager.default.isReadableFile(atPath: $0) }
        }
    }

    private static var installedRuntime: Runtime? {
        if let resources = Bundle.main.resourceURL {
            let bundled = Runtime(
                executable: Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/tinyasr-stream"),
                models: resources.appendingPathComponent("tinyasr", isDirectory: true)
            )
            if bundled.isAvailable { return bundled }
        }
        let directory = URL.applicationSupportDirectory.appendingPathComponent("VoiceTuT/tinyasr", isDirectory: true)
        let legacy = Runtime(executable: directory.appendingPathComponent("tinyasr-stream"), models: directory)
        return legacy.isAvailable ? legacy : nil
    }

    static var isInstalled: Bool { installedRuntime != nil }

    static func startIfInstalled() -> StreamingRecognition? {
        guard let runtime = installedRuntime else { return nil }
        return StreamingRecognition(runtime: runtime)
    }

    private init?(runtime: Runtime) {
        guard fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else { return nil }

        process.executableURL = runtime.executable
        process.arguments = runtime.modelArguments
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let exited = DispatchGroup()
        exited.enter()
        process.terminationHandler = { _ in exited.leave() }
        do {
            try process.run()
        } catch {
            exited.leave()
            Self.diagnostics.error("TinyASR helper failed to launch (code \((error as NSError).code, privacy: .public))")
            return nil
        }

        let reader = output.fileHandleForReading
        let worker = process
        let result = self.result.continuation
        let queue = DispatchQueue.global(qos: .userInitiated)
        queue.async {
            let bytes = try? reader.readToEnd()
            exited.notify(queue: queue) {
                let status = worker.terminationStatus
                let text = status == 0 ? Self.transcript(bytes) : nil
                if status != 0 {
                    Self.diagnostics.error("TinyASR helper ended with status \(status, privacy: .public)")
                } else if text == nil {
                    Self.diagnostics.notice("TinyASR helper produced no usable text")
                }
                result.yield(text)
                result.finish()
            }
        }
    }

    func append(_ samples: UnsafePointer<Float>, count: Int) {
        inputLock.lock()
        defer { inputLock.unlock() }
        guard acceptingInput else { return }
        guard pendingChunks.wait(timeout: .now()) == .success else {
            acceptingInput = false
            failure = .inputBacklog
            DispatchQueue.global().async { self.stopWorker() }
            return
        }

        let bytes = Data(bytes: samples, count: count * MemoryLayout<Float>.size)
        inputQueue.async {
            defer { self.pendingChunks.signal() }
            guard !self.inputClosed else { return }
            do {
                try self.input.fileHandleForWriting.write(contentsOf: bytes)
            } catch {
                self.markFailure(.pipeWrite)
                self.closeInput()
            }
        }
    }

    func cancel() {
        markFailure(.cancelled)
        result.continuation.finish()
        stopWorker()
        inputQueue.async { self.closeInput() }
    }

    func finish(recording: URL? = nil, timeoutSeconds: TimeInterval = 3) async -> String? {
        inputLock.withLock { acceptingInput = false }
        inputQueue.async {
            defer { self.closeInput() }
            if let recording, !self.inputClosed {
                self.feedRecording(recording)
            }
        }
        let timeout = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.markFailure(.timeout)
            self.result.continuation.finish()
            self.stopWorker()
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeoutSeconds, execute: timeout)
        defer { timeout.cancel() }
        let text = await withTaskCancellationHandler {
            var iterator = result.stream.makeAsyncIterator()
            return await iterator.next() ?? nil
        } onCancel: {
            self.cancel()
        }
        if let failure = inputLock.withLock({ failure }) {
            Self.diagnostics.notice("TinyASR interrupted: \(failure.rawValue, privacy: .public)")
            return nil
        }
        return text
    }

    private func markFailure(_ reason: Failure) {
        inputLock.withLock {
            acceptingInput = false
            if failure == nil { failure = reason }
        }
    }

    // Used if the audio engine could not stream, but the system recorder did
    // save a WAV. Write on the same queue so the pipe provides backpressure.
    private func feedRecording(_ url: URL) {
        do {
            let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
            let format = file.processingFormat
            guard format.sampleRate == 16_000, format.channelCount == 1,
                  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096) else {
                markFailure(.unreadableAudio)
                return
            }
            while process.isRunning, file.framePosition < file.length {
                try file.read(into: buffer)
                guard buffer.frameLength > 0, let samples = buffer.floatChannelData?[0] else { break }
                let bytes = Data(bytes: samples, count: Int(buffer.frameLength) * MemoryLayout<Float>.size)
                try input.fileHandleForWriting.write(contentsOf: bytes)
            }
        } catch {
            markFailure(.unreadableAudio)
            stopWorker()
        }
    }

    private func closeInput() {
        guard !inputClosed else { return }
        inputClosed = true
        try? input.fileHandleForWriting.close()
    }

    private func stopWorker() {
        // This is an unresponsive or cancelled helper owned by this recording.
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    }

    static func transcript(_ bytes: Data?) -> String? {
        struct Word: Decodable {
            let text: String
            let join: Bool?
        }
        struct Event: Decodable {
            let type: String
            let words: [Word]?
        }

        guard let bytes, let output = String(data: bytes, encoding: .utf8) else { return nil }
        let decoder = JSONDecoder()
        var text = ""
        for line in output.split(separator: "\n") {
            guard let events = try? decoder.decode([Event].self, from: Data(line.utf8)) else { return nil }
            for event in events where event.type == "commit" || event.type == "replace" {
                if event.type == "replace" { text = "" }
                for word in event.words ?? [] {
                    if !text.isEmpty && word.join != true { text += " " }
                    text += word.text
                }
            }
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text
    }
}
