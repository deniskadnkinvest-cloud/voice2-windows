import Darwin
import Foundation
import OSLog

enum Whisper {
    private static let logger = Logger(subsystem: "com.voicetut.local", category: "dictation")

    private final class Worker: @unchecked Sendable {
        private let lock = NSLock()
        private var process: Process?
        private var stopped = false

        func attach(_ process: Process) {
            lock.withLock {
                self.process = process
                if stopped, process.isRunning { kill(process.processIdentifier, SIGKILL) }
            }
        }

        @discardableResult
        func stop() -> Bool {
            lock.withLock {
                stopped = true
                guard let process, process.isRunning else { return false }
                return kill(process.processIdentifier, SIGKILL) == 0
            }
        }
    }

    static var cli: String { Bundle.main.resourcePath! + "/whisper-cli" }

    /// Путь к модели — берём из ModelManager (user-downloaded или legacy bundled).
    /// Если оператор ещё не скачал ни одну модель — возвращает nil и run() сообщает в лог.
    @MainActor
    static var model: String? { ModelManager.shared.currentModelPath() }

    static func run(wav: URL, lang: String = "ru", initialPrompt: String = "") async -> String? {
        guard FileManager.default.fileExists(atPath: cli) else {
            print("[Whisper] cli not found: \(cli)"); return nil
        }
        guard let model = await Whisper.model else {
            print("[Whisper] model not configured — run onboarding")
            return nil
        }
        guard FileManager.default.fileExists(atPath: model) else {
            print("[Whisper] model not found at: \(model)")
            return nil
        }

        let p = Process()
        p.executableURL = URL(fileURLWithPath: cli)
        var args = ["-m", model, "-f", wav.path, "-l", lang, "--no-timestamps", "-np"]
        let trimmedPrompt = initialPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedPrompt.isEmpty {
            args.append(contentsOf: ["--prompt", trimmedPrompt, "--carry-initial-prompt"])
        }
        p.arguments = args

        let outPipe = Pipe(), errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError  = errPipe

        let worker = Worker()
        let raw = await withTaskCancellationHandler {
            guard !Task.isCancelled else { return "" }
            do {
                try p.run()
            } catch {
                logger.error("Whisper launch failed")
                return ""
            }
            worker.attach(p)
            let timeout = DispatchWorkItem {
                if worker.stop() { logger.error("Whisper exceeded its 90-second limit") }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 90, execute: timeout)
            defer { timeout.cancel() }

            async let stderr = read(errPipe.fileHandleForReading)
            async let stdout = read(outPipe.fileHandleForReading)
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                DispatchQueue.global().async {
                    p.waitUntilExit()
                    continuation.resume()
                }
            }
            _ = await stderr
            let output = await stdout
            guard !Task.isCancelled, p.terminationStatus == 0 else { return "" }
            return String(data: output, encoding: .utf8) ?? ""
        } onCancel: {
            worker.stop()
        }

        let text = raw
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("[BLANK") && !$0.hasPrefix("[_BEG_") }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return text.isEmpty ? nil : text
    }

    private static func read(_ handle: FileHandle) async -> Data {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                continuation.resume(returning: (try? handle.readToEnd()) ?? Data())
            }
        }
    }
}
