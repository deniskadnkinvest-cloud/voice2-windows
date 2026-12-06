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

    private static var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/VoiceTuT/tinyasr", isDirectory: true)
    }

    static var isInstalled: Bool {
        let directory = directory
        let files = FileManager.default
        return files.isExecutableFile(atPath: directory.appendingPathComponent("tinyasr-stream").path)
            && files.isReadableFile(atPath: directory.appendingPathComponent("en-ru-uk.tzf").path)
            && files.isReadableFile(atPath: directory.appendingPathComponent("silero_vad.onnx").path)
    }

    static func startIfInstalled() -> StreamingRecognition? {
        guard isInstalled else { return nil }
        return StreamingRecognition(directory: directory)
    }

    private init?(directory: URL) {
        guard fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else { return nil }

        process.executableURL = directory.appendingPathComponent("tinyasr-stream")
        process.arguments = ["en-ru-uk.tzf", "silero_vad.onnx"].map { directory.appendingPathComponent($0).path }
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

    func finish() async -> String? {
        inputLock.withLock { acceptingInput = false }
        inputQueue.async { self.closeInput() }
        let timeout = DispatchWorkItem { [weak self] in self?.stopWorker() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 3, execute: timeout)
        let text = await result?.value
        timeout.cancel()
        return inputLock.withLock { failed ? nil : text }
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
