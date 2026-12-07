import AVFoundation
import Darwin
import Foundation

/// One local TinyASR process per recording. The audio thread only copies and enqueues samples.
final class StreamingRecognition: @unchecked Sendable {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let inputQueue = DispatchQueue(label: "com.voicetut.recognition.input", qos: .userInitiated)
    private let pendingChunks = DispatchSemaphore(value: 64)
    private let inputLock = NSLock()
    private var acceptingInput = true
    private var failed = false
    private var inputClosed = false
    private var result: Task<String?, Never>?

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
        do {
            try process.run()
        } catch {
            return nil
        }

        let reader = output.fileHandleForReading
        let worker = process
        result = Task {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    let bytes = try? reader.readToEnd()
                    worker.waitUntilExit()
                    continuation.resume(returning: worker.terminationStatus == 0 ? Self.transcript(bytes) : nil)
                }
            }
        }
    }

    func append(_ samples: UnsafePointer<Float>, count: Int) {
        inputLock.lock()
        defer { inputLock.unlock() }
        guard acceptingInput else { return }
        guard pendingChunks.wait(timeout: .now()) == .success else {
            acceptingInput = false
            failed = true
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
                self.inputLock.withLock {
                    self.acceptingInput = false
                    self.failed = true
                }
                self.closeInput()
            }
        }
    }

    func cancel() {
        inputLock.lock()
        acceptingInput = false
        failed = true
        inputLock.unlock()
        stopWorker()
        inputQueue.async { self.closeInput() }
    }

    func finish(recording: URL? = nil) async -> String? {
        inputLock.withLock { acceptingInput = false }
        inputQueue.async {
            defer { self.closeInput() }
            if let recording, !self.inputClosed {
                self.feedRecording(recording)
            }
        }
        let timeout = DispatchWorkItem { [weak self] in self?.stopWorker() }
        DispatchQueue.global().asyncAfter(deadline: .now() + (recording == nil ? 3 : 90), execute: timeout)
        let text = await result?.value
        timeout.cancel()
        return inputLock.withLock { failed ? nil : text }
    }

    // Used if the audio engine could not stream, but the system recorder did
    // save a WAV. Write on the same queue so the pipe provides backpressure.
    private func feedRecording(_ url: URL) {
        do {
            let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
            let format = file.processingFormat
            guard format.sampleRate == 16_000, format.channelCount == 1,
                  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096) else {
                inputLock.withLock { failed = true }
                return
            }
            while process.isRunning, file.framePosition < file.length {
                try file.read(into: buffer)
                guard buffer.frameLength > 0, let samples = buffer.floatChannelData?[0] else { break }
                let bytes = Data(bytes: samples, count: Int(buffer.frameLength) * MemoryLayout<Float>.size)
                try input.fileHandleForWriting.write(contentsOf: bytes)
            }
        } catch {
            inputLock.withLock { failed = true }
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
