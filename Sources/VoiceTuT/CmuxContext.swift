import Darwin
import Foundation

enum CmuxContext {
    static let bundleIdentifier = "com.cmuxterm.app"
    static let preferenceKey = "v2.recognition.cmuxContext"
    private static let lineLimit = 120
    private static let termLimit = 64
    private static let executable = URL(fileURLWithPath: "/Applications/cmux.app/Contents/Resources/bin/cmux")
    private static let candidate = try! NSRegularExpression(pattern: #"(?<![\p{L}\p{N}_./@-])[A-Za-z][A-Za-z0-9]{2,31}(?![\p{L}\p{N}_/@-])"#)
    private static let contextualAliases: [String: (canonical: String, aliases: [String])] = [
        "api": ("API", ["апи", "эй пи ай"]),
        "cmux": ("cmux", ["смюкс", "кмюкс", "смакс", "симукс"]),
        "github": ("GitHub", ["гитхаб", "гит хаб"]),
        "qurylys": ("Qurylys", ["курылыс", "курылис", "құрылыс"])
    ]
    private static let insertInTerminal = try! NSRegularExpression(
        pattern: #"(?<![\p{L}\p{N}])(вставить\s+)всему(?=\s+и\s)"#, options: .caseInsensitive
    )
    private static let throughTerminal = try! NSRegularExpression(
        pattern: #"(?<![\p{L}\p{N}])(через\s+)CMO(?![\p{L}\p{N}])"#, options: .caseInsensitive
    )
    private static let terminalMention = try! NSRegularExpression(
        pattern: #"(?<![\p{L}\p{N}])cmux(?![\p{L}\p{N}])"#, options: .caseInsensitive
    )
    private static let word = try! NSRegularExpression(pattern: #"[\p{L}\p{M}\p{N}]+"#)

    private struct Focus: Decodable {
        struct Surface: Decodable {
            let window_ref: String
            let workspace_ref: String
            let surface_ref: String
            let surface_type: String
        }
        let focused: Surface?
    }

    private struct Screen: Decodable {
        let text: String
    }

    static func capture() async -> [String] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: readActiveTerminal())
            }
        }
    }

    private static func readActiveTerminal() -> [String] {
        let decoder = JSONDecoder()
        guard let identity = run(["--json", "identify", "--no-caller"]),
              let focus = (try? decoder.decode(Focus.self, from: identity))?.focused,
              focus.surface_type == "terminal",
              let screenData = run([
                "--json", "read-screen", "--window", focus.window_ref,
                "--workspace", focus.workspace_ref, "--surface", focus.surface_ref, "--lines", String(lineLimit)
              ]),
              let screen = try? decoder.decode(Screen.self, from: screenData)
        else { return [] }
        return terms(in: screen.text)
    }

    private static func run(_ arguments: [String]) -> Data? {
        let process = Process()
        let output = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        process.environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("CMUX_") }
        do {
            try process.run()
        } catch {
            return nil
        }

        let reader = output.fileHandleForReading
        let deadline = DispatchTime.now() + .milliseconds(600)
        defer {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            try? reader.close()
        }

        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 8192)
        var stream = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
        while DispatchTime.now() < deadline {
            let remaining = deadline.uptimeNanoseconds - min(deadline.uptimeNanoseconds, DispatchTime.now().uptimeNanoseconds)
            let timeout = Int32((remaining + 999_999) / 1_000_000)
            let ready = poll(&stream, 1, timeout)
            if ready < 0 && errno == EINTR { continue }
            guard ready > 0, stream.revents & Int16(POLLIN | POLLHUP) != 0 else { return nil }
            let count = buffer.withUnsafeMutableBytes { Darwin.read(stream.fd, $0.baseAddress, $0.count) }
            if count < 0 && errno == EINTR { continue }
            guard count >= 0, data.count + count <= 64 * 1024 else { return nil }

            if count == 0 {
                while process.isRunning && DispatchTime.now() < deadline {
                    usleep(1_000)
                }
                return !process.isRunning && process.terminationStatus == 0 ? data : nil
            }
            data.append(contentsOf: buffer.prefix(count))
        }
        return nil
    }

    static func terms(in screen: String) -> [String] {
        var terms: [String] = []
        var seen = Set<String>()
        for line in screen.split(whereSeparator: \.isNewline).suffix(lineLimit).reversed() {
            let text = String(line)
            for match in candidate.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
                guard let range = Range(match.range, in: text) else { continue }
                let term = String(text[range])
                let uppercase = term.filter(\.isUppercase)
                let isMarked = range.lowerBound > text.startIndex && range.upperBound < text.endIndex
                    && text[text.index(before: range.lowerBound)] == "\u{60}" && text[range.upperBound] == "\u{60}"
                let isTitleCase = term.first?.isUppercase == true && term.count >= 5
                guard isMarked || uppercase.count >= 2 || isTitleCase || contextualAliases[term.lowercased()] != nil
                else { continue }
                if seen.insert(term.lowercased()).inserted { terms.append(term) }
                if terms.count == termLimit { return terms }
            }
        }
        return terms
    }

    static func apply(_ terms: [String], to transcript: String) -> String {
        guard !terms.isEmpty else { return transcript }
        var text = transcript
        if terms.contains(where: { $0.lowercased() == "cmux" }) {
            text = insertInTerminal.stringByReplacingMatches(
                in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "$1в cmux"
            )
            let range = NSRange(text.startIndex..., in: text)
            if terminalMention.firstMatch(in: text, range: range) != nil,
               !terms.contains(where: { $0.uppercased() == "CMO" }) {
                text = throughTerminal.stringByReplacingMatches(in: text, range: range, withTemplate: "$1cmux")
            }
        }
        var spellings: [String: Set<String>] = [:]
        for term in terms {
            let known = contextualAliases[term.lowercased()]
            let canonical = known?.canonical ?? term
            let key = sound(term)
            if key.count >= 4 { spellings[key, default: []].insert(canonical) }
            for alias in known?.aliases ?? [] {
                spellings[sound(alias), default: []].insert(canonical)
            }
        }
        let matches = word.matches(in: text, range: NSRange(text.startIndex..., in: text))
        let isRussianDictation = hasCyrillic(text)
        let original = text as NSString
        let result = NSMutableString(string: text)
        var index = matches.count - 1
        while index >= 0 {
            let firstIndex = max(0, index - 2)
            var count = 1
            for start in firstIndex...index {
                let first = matches[start].range
                let last = matches[index].range
                let span = NSRange(location: first.location, length: NSMaxRange(last) - first.location)
                let spoken = original.substring(with: span)
                guard spoken.count <= 40,
                      spoken.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || CharacterSet.whitespaces.contains($0) })
                else { continue }
                let key = sound(spoken)
                guard let choices = spellings[key], choices.count == 1,
                      let canonical = choices.first else { continue }
                let isSplitLatinName = isRussianDictation && start < index
                    && canonical.filter(\.isUppercase).count > 1
                    && spoken.filter { !$0.isWhitespace }.lowercased() == canonical.lowercased()
                guard hasCyrillic(spoken) || isSplitLatinName else { continue }
                result.replaceCharacters(in: span, with: canonical)
                count = index - start + 1
                break
            }
            index -= count
        }
        return result as String
    }

    private static func hasCyrillic(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x0400...0x052F).contains($0.value) }
    }

    private static func sound(_ text: String) -> String {
        let latin = text.applyingTransform(.toLatin, reverse: false) ?? text
        return latin.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
            .replacingOccurrences(of: "wh", with: "v")
            .replacingOccurrences(of: "w", with: "v")
            .replacingOccurrences(of: "ph", with: "f")
            .replacingOccurrences(of: "ou", with: "o")
    }
}
