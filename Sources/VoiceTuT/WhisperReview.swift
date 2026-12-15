import Darwin
import Foundation

struct WhisperComparison: Codable, Equatable, Sendable {
    struct Change: Codable, Equatable, Sendable {
        let location: Int
        let length: Int
        let suggestion: String

        var range: NSRange { NSRange(location: location, length: length) }

        func replacement(in original: String, at index: String.Index) -> String {
            guard length == 0 else { return suggestion }
            let preceding = index > original.startIndex ? original[original.index(before: index)] : nil
            let following = index < original.endIndex ? original[index] : nil
            let left = preceding.map { !$0.isWhitespace && !"([{«".contains($0) } ?? false
            let right = following.map { $0.isLetter || $0.isNumber } ?? false
            return (left ? " " : "") + suggestion + (right ? " " : "")
        }
    }

    let alternative: String
    let changes: [Change]

    private struct Token {
        let key: String
        let range: NSRange
    }

    private static let words = try! NSRegularExpression(pattern: #"[\p{L}\p{N}][\p{L}\p{M}\p{N}]*"#)

    private static func tokens(in text: String) -> [Token] {
        let source = text as NSString
        return words.matches(in: text, range: NSRange(location: 0, length: source.length)).map {
            let key = source.substring(with: $0.range).lowercased()
            return Token(key: key, range: $0.range)
        }
    }

    static func compare(original: String, alternative: String) -> WhisperComparison {
        let before = tokens(in: original)
        let after = tokens(in: alternative)
        let difference = after.map(\.key).difference(from: before.map(\.key))
        let removals = Set(difference.removals.compactMap {
            if case .remove(let offset, _, _) = $0 { return offset }
            return nil
        })
        let insertions = Set(difference.insertions.compactMap {
            if case .insert(let offset, _, _) = $0 { return offset }
            return nil
        })
        let alternativeText = alternative as NSString
        var changes: [Change] = []
        var i = 0
        var j = 0
        while i < before.count || j < after.count {
            let start = i
            let replacementStart = j
            while removals.contains(i) { i += 1 }
            while insertions.contains(j) { j += 1 }
            if i == start && j == replacementStart {
                i += 1
                j += 1
                continue
            }

            var startOffset = start == before.count ? before.last.map { NSMaxRange($0.range) } ?? 0
                : before[start].range.location
            if i == start, start > 0, start < before.count, replacementStart > 0, j < after.count {
                let previousEnd = NSMaxRange(before[start - 1].range)
                let sourceSeparator = (original as NSString).substring(
                    with: NSRange(location: previousEnd, length: startOffset - previousEnd)
                )
                let leftEnd = NSMaxRange(after[replacementStart - 1].range)
                let leftSeparator = alternativeText.substring(
                    with: NSRange(location: leftEnd, length: after[replacementStart].range.location - leftEnd)
                )
                let rightEnd = NSMaxRange(after[j - 1].range)
                let rightSeparator = alternativeText.substring(
                    with: NSRange(location: rightEnd, length: after[j].range.location - rightEnd)
                )
                let hasPunctuation: (String) -> Bool = { $0.contains(where: \.isPunctuation) }
                if hasPunctuation(sourceSeparator), !hasPunctuation(leftSeparator), hasPunctuation(rightSeparator) {
                    startOffset = previousEnd
                }
            }
            let endOffset = i > start ? NSMaxRange(before[i - 1].range) : startOffset
            let suggestion: String
            if j > replacementStart {
                let offset = after[replacementStart].range.location
                suggestion = alternativeText.substring(with: NSRange(location: offset,
                                                                      length: NSMaxRange(after[j - 1].range) - offset))
            } else {
                suggestion = ""
            }
            changes.append(Change(location: startOffset, length: endOffset - startOffset, suggestion: suggestion))
        }
        return WhisperComparison(alternative: alternative, changes: changes)
    }

    func applying(_ selected: Set<Int>, to text: String) -> String {
        let result = NSMutableString(string: text)
        for index in selected.sorted(by: >) where changes.indices.contains(index) {
            let change = changes[index]
            guard !change.suggestion.isEmpty, let range = Range(change.range, in: text) else { continue }
            result.replaceCharacters(in: change.range, with: change.replacement(in: text, at: range.lowerBound))
        }
        return result as String
    }
}

struct WhisperReviewRuntime: Sendable {
    static let enabledKey = "v2.whisperReview.enabled"
    static let modelDirectory = URL.applicationSupportDirectory.appendingPathComponent("VoiceTuT/models", isDirectory: true)
    static let modelURL = modelDirectory.appendingPathComponent("ggml-large-v3-turbo.bin")
    static let modelBytes = 1_624_555_275

    let executable: URL
    let model: URL

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    static var hasModel: Bool {
        FileManager.default.isReadableFile(atPath: modelURL.path)
            && (try? modelURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) == modelBytes
    }

    static var executableURL: URL? {
        let candidates = [URL(fileURLWithPath: "/opt/homebrew/bin/whisper-cli"),
                          URL(fileURLWithPath: "/usr/local/bin/whisper-cli")]
        return candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) })
    }

    static var installed: Self? {
        guard let executable = executableURL, hasModel else { return nil }
        return Self(executable: executable, model: modelURL)
    }
}

final class WhisperReviewJob: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false

    func compare(audio: URL, original: String, runtime: WhisperReviewRuntime) async -> WhisperComparison? {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    let comparison = self.transcribe(audio: audio, runtime: runtime).map {
                        WhisperComparison.compare(original: original, alternative: $0)
                    }
                    continuation.resume(returning: comparison)
                }
            }
        } onCancel: {
            self.cancel()
        }
    }

    private func transcribe(audio: URL, runtime: WhisperReviewRuntime) -> String? {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent("voicetut-whisper-\(UUID().uuidString)")
        do {
            try files.createDirectory(at: directory, withIntermediateDirectories: false,
                                      attributes: [.posixPermissions: 0o700])
        } catch {
            return nil
        }
        defer { try? files.removeItem(at: directory) }

        let output = directory.appendingPathComponent("result")
        let worker = Process()
        worker.executableURL = runtime.executable
        worker.arguments = ["-m", runtime.model.path, "-f", audio.path, "-t", "2", "-l", "auto",
                            "-np", "-nt", "-otxt", "-of", output.path]
        worker.standardInput = FileHandle.nullDevice
        worker.standardOutput = FileHandle.nullDevice
        worker.standardError = FileHandle.nullDevice
        do {
            let started = try lock.withLock {
                guard !cancelled else { return false }
                try worker.run()
                process = worker
                return true
            }
            guard started else { return nil }
        } catch {
            return nil
        }

        let fileSize = (try? audio.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let deadline = DispatchWorkItem { [weak self] in self?.cancel() }
        DispatchQueue.global(qos: .utility).asyncAfter(
            deadline: .now() + max(120, 60 + 4 * Double(fileSize) / 32_000), execute: deadline
        )
        worker.waitUntilExit()
        deadline.cancel()
        let failed = lock.withLock {
            process = nil
            return cancelled || worker.terminationStatus != 0
        }
        guard !failed,
              let text = try? String(contentsOf: output.appendingPathExtension("txt"), encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    private func cancel() {
        lock.withLock {
            cancelled = true
            if let process, process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
    }
}
