import Darwin
import Foundation

enum CmuxContext {
    static let bundleIdentifier = "com.cmuxterm.app"
    static let lineLimit = 120
    private static let termLimit = 512
    private static let russianTermLimit = 96
    private static let executable = URL(fileURLWithPath: "/Applications/cmux.app/Contents/Resources/bin/cmux")
    private static let candidate = try! NSRegularExpression(pattern: #"(?<![\p{L}\p{N}_./@-])[A-Za-z][A-Za-z0-9]{2,31}(?![\p{L}\p{N}_/@-])"#)
    private static let readableDomain = try! NSRegularExpression(
        pattern: #"(?<![\p{L}\p{N}_./@-])inbox\.eu(?![\p{L}\p{N}_./@-])"#, options: .caseInsensitive
    )
    private static let qwenName = try! NSRegularExpression(
        pattern: #"(?i)(?<![\p{L}\p{N}_./@-])qwen[ \t]*[0-9](?![\p{L}\p{N}_/@-]|\.[0-9])"#
    )
    private static let qwenVersion = try! NSRegularExpression(pattern: #"(?i)^qwen[ \t]*([0-9])$"#)
    private static let titlePhrase = try! NSRegularExpression(
        pattern: #"(?<![\p{L}\p{N}_./@-])(?:[A-Z][A-Za-z0-9]{1,31}[ \t]+){1,2}[A-Z][A-Za-z0-9]{1,31}(?![\p{L}\p{N}_/@-])"#
    )
    private static let russianWord = try! NSRegularExpression(
        pattern: #"(?<![\p{L}\p{N}_./@-])[А-ЯЁ][А-Яа-яЁё]{1,31}(?![\p{L}\p{N}_/@-])"#
    )
    private static let quotedRussianTitle = try! NSRegularExpression(
        pattern: #"(?:«|")([А-ЯЁ][А-Яа-яЁё]{1,30}(?:[ \t]+[А-Яа-яЁё]{2,31}){0,2})(?:»|")"#
    )
    private static let ordinaryRussianCaps: Set<String> = [
        "ДА", "НЕТ", "НЕ", "НО", "НА", "ПО", "ИЗ", "ИМ", "ОН", "ОНИ", "ВЫ", "МЫ",
        "НИ", "ЗА", "ДО", "ОТ", "ТО", "ТЫ", "СО", "НУ", "ВСЁ", "ВСЕ", "ИЛИ",
        "ВАС", "НАС", "ИМЯ", "МИР", "СРОК", "ТЕКСТ"
    ]
    private static let russianVowels = Set("АЕЁИОУЫЭЮЯ")
    private static let russianOneLetterWords = Set("авикосуя")
    private static let commonRussianAcronyms: Set<String> = ["ИИ", "АО", "ООО", "ПАО", "ЕАЭС", "МГУ", "ООН", "СНГ", "ЦОН", "СМИ", "НКО", "МФО"]
    private static let contextRussianNames: [String: [String]] = [
        "роскомнадзор": ["роском надзор"],
        "минцифры": ["мин цифры"],
        "алматы": []
    ]
    private static let russianLetterNames: [Character: String] = [
        "А": "а", "Б": "бэ", "В": "вэ", "Г": "гэ", "Д": "дэ", "Е": "е", "Ж": "жэ",
        "З": "зэ", "И": "и", "К": "ка", "Л": "эль", "М": "эм", "Н": "эн", "О": "о",
        "П": "пэ", "Р": "эр", "С": "эс", "Т": "тэ", "У": "у", "Ф": "эф", "Х": "ха",
        "Ц": "цэ", "Ч": "чэ", "Ш": "ша", "Щ": "ща", "Э": "э", "Ю": "ю", "Я": "я"
    ]

    private static let contextualAliases: [String: (canonical: String, aliases: [String])] = [
        "api": ("API", ["апи", "эй пи ай"]),
        "claude": ("Claude", ["клод", "клауд", "клауде"]),
        "cmux": ("cmux", ["смюкс", "кмюкс", "смакс", "симукс"]),
        "codex": ("Codex", ["кодекс", "кодекса", "кодес", "кодэкс"]),
        "docker": ("Docker", ["докер", "докера"]),
        "gemini": ("Gemini", ["джемини", "джеминай"]),
        "github": ("GitHub", ["гитхаб", "гит хаб"]),
        "huggingface": ("Hugging Face", ["hugen face", "huggen face", "haggen face", "хаггинг фейс", "хагинг фейс"]),
        "playwright": ("Playwright", ["playwrite", "play write", "плейрайт", "плей райт"]),
        "neokens": ("Neokens", ["неокин", "неокен", "неокенс", "neokin"]),
        "openrouter": ("OpenRouter", ["опен роутер", "оупен роутер", "опен рутер"]),
        "speakingclub": ("Speaking Club", ["спикинг клаб", "спикинг клуб"]),
        "inbox.eu": ("inbox.eu", ["инбокс EU", "инбокс еу", "инбокс ю", "инбокс и ю"]),
        "miniapp": ("Mini App", ["миниап", "миниапп", "мини апп"]),
        "qurylys": ("Qurylys", ["курылыс", "курылис", "құрылыс"]),
        "tribute": ("Tribute", ["трибют", "трибьют", "трибут"]),
        "wayforpay": ("WayForPay", ["вей фор пей", "вэй фор пэй", "wave or pay", "way for pay"]),
        "whisper": ("Whisper", [])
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

    struct Correction: Hashable, Codable, Sendable {
        let raw: String
        let canonical: String

        static func key(_ text: String) -> String {
            text.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
        }
    }

    struct Target: Decodable, Equatable, Sendable {
        let windowRef: String
        let workspaceRef: String
        let surfaceRef: String
        let surfaceType: String
    }

    struct Capture: Sendable {
        let lineCount: Int
        let terms: [String]
    }

    private struct Identity: Decodable {
        let focused: Target?
    }

    private struct Screen: Decodable {
        let windowRef: String
        let workspaceRef: String
        let surfaceRef: String
        let text: String
    }

    static func focusedSurface() -> Target? {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let data = run(["--json", "identify", "--no-caller"]) else { return nil }
        return try? decoder.decode(Identity.self, from: data).focused
    }

    static func focusedTerminal() -> Target? {
        guard let target = focusedSurface(), target.surfaceType == "terminal" else { return nil }
        return target
    }

    static func capture() -> Capture? {
        guard let target = focusedTerminal() else { return nil }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let data = run(["--json", "read-screen", "--window", target.windowRef,
                              "--workspace", target.workspaceRef, "--surface", target.surfaceRef,
                              "--scrollback", "--lines", String(lineLimit)]),
              let screen = try? decoder.decode(Screen.self, from: data),
              screen.windowRef == target.windowRef, screen.workspaceRef == target.workspaceRef,
              screen.surfaceRef == target.surfaceRef else { return nil }
        let lines = recentLines(in: screen.text)
        return Capture(lineCount: lines.count, terms: terms(in: lines))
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
        let deadline = DispatchTime.now() + .milliseconds(900)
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
            guard count >= 0, data.count + count <= 512 * 1024 else { return nil }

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

    private static func recentLines(in screen: String) -> ArraySlice<Substring> {
        var lines = screen.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        if lines.last?.isEmpty == true { lines.removeLast() }
        return lines.suffix(lineLimit)
    }

    static func terms(in screen: String) -> [String] {
        terms(in: recentLines(in: screen))
    }

    private static func terms(in lines: ArraySlice<Substring>) -> [String] {
        var terms: [String] = []
        var russianTerms: [String] = []
        var seen = Set<String>()
        for line in lines.reversed() {
            for term in candidates(in: String(line)) {
                if hasCyrillic(term) {
                    if russianTerms.count < russianTermLimit, seen.insert(term).inserted {
                        russianTerms.append(term)
                    }
                } else if terms.count < termLimit, seen.insert(compact(term)).inserted {
                    terms.append(term)
                }
            }
            if terms.count == termLimit, russianTerms.count == russianTermLimit { break }
        }
        return terms + russianTerms
    }

    private static func candidates(in text: String) -> [String] {
        let range = NSRange(text.startIndex..., in: text)
        let phrases: [String] = titlePhrase.matches(in: text, range: range).reversed().flatMap { match -> [String] in
            guard let span = Range(match.range, in: text) else { return [] }
            let words = text[span].split(whereSeparator: \.isWhitespace)
            let phrase = words.joined(separator: " ")
            guard words.count == 3 else { return [phrase] }
            return [phrase, words.suffix(2).joined(separator: " "), words.prefix(2).joined(separator: " ")]
        }

        let words: [String] = candidate.matches(in: text, range: range).reversed().compactMap { match in
            guard let span = Range(match.range, in: text) else { return nil }
            let term = String(text[span])
            let isMarked = span.lowerBound > text.startIndex && span.upperBound < text.endIndex
                && text[text.index(before: span.lowerBound)] == "\u{60}" && text[span.upperBound] == "\u{60}"
            let isTitleCase = term.first?.isUppercase == true && term.count >= 5
            guard isMarked || term.filter(\.isUppercase).count >= 2
                    || isTitleCase || contextualAliases[compact(term)] != nil
            else { return nil }
            return term
        }
        let domains = readableDomain.matches(in: text, range: range).compactMap { match in
            Range(match.range, in: text).map { String(text[$0]) }
        }
        let modelNames = qwenName.matches(in: text, range: range).compactMap { match in
            Range(match.range, in: text).map { String(text[$0]) }
        }
        let quotedNames = quotedRussianTitle.matches(in: text, range: range).reversed().compactMap {
            Range($0.range(at: 1), in: text).map { String(text[$0]) }
        }
        let russianWords = russianWord.matches(in: text, range: range).reversed().compactMap { match -> String? in
            guard let span = Range(match.range, in: text) else { return nil }
            let term = String(text[span])
            if term.allSatisfy(\.isUppercase) {
                return isRussianAcronym(term) || canSpellRussianAcronym(term) ? term : nil
            }
            let previous = text[..<span.lowerBound].last(where: { !$0.isWhitespace })
            return contextRussianNames[Correction.key(term)] != nil
                || (term.count >= 4 && previous?.isLetter == true) ? term : nil
        }
        return domains + modelNames + phrases + words + quotedNames + russianWords
    }

    static func apply(_ terms: [String], to transcript: String, learned: [Correction] = []) -> String {
        resolve(terms, in: transcript, learned: learned).text
    }

    static func resolve(_ terms: [String], in transcript: String, learned: [Correction] = [])
        -> (text: String, observations: Set<Correction>, suggestions: Set<Correction>) {
        guard !terms.isEmpty || !learned.isEmpty else { return (transcript, [], []) }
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
        var russianSpellings: [String: Set<String>] = [:]
        var russianSpelledAcronyms: [String: Set<String>] = [:]
        var latinAliases = Set<String>()
        var namesByInitial: [Character: [String: Set<String>]] = [:]
        for term in terms {
            if hasCyrillic(term) {
                let key = Correction.key(term)
                if !term.allSatisfy(\.isUppercase) || isRussianAcronym(term) {
                    russianSpellings[key, default: []].insert(term)
                    for alias in contextRussianNames[key] ?? [] {
                        russianSpellings[Correction.key(alias), default: []].insert(term)
                    }
                }
                if canSpellRussianAcronym(term) {
                    let letters = term.compactMap { russianLetterNames[$0] }
                    let initials = term.map { String($0).lowercased() }
                    for alias in [initials, letters] where alias.count == term.count {
                        guard !alias.allSatisfy({ $0.count == 1 && $0.first.map(russianOneLetterWords.contains) == true })
                        else { continue }
                        russianSpelledAcronyms[spelledRussianKey(alias.joined(separator: " ")), default: []].insert(term)
                    }
                }
                continue
            }
            let known = contextualAliases[compact(term)]
            let range = NSRange(term.startIndex..., in: term)
            let version = qwenVersion.firstMatch(in: term, range: range)
                .flatMap { Range($0.range(at: 1), in: term) }.map { String(term[$0]) }
            let canonical = known?.canonical ?? version.map { "Qwen\($0)" } ?? term
            let key = sound(term)
            if key.count >= 4 { spellings[key, default: []].insert(canonical) }
            if term.allSatisfy({ $0.isASCII && $0.isLetter }), key.count >= 5, let initial = key.first {
                namesByInitial[initial, default: [:]][key, default: []].insert(canonical)
            }
            var aliases = known?.aliases ?? []
            if let version {
                aliases += ["qn\(version)", "квен \(version)", "куэн \(version)", "кьювен \(version)"]
            }
            for alias in aliases {
                let key = sound(alias)
                spellings[key, default: []].insert(canonical)
                if !hasCyrillic(alias) { latinAliases.insert(compact(alias)) }
            }
        }
        let visible = Set(terms.map(compact))
        if visible.contains("claude"), visible.contains("codex") {
            for alias in ["cloud codex", "clot codex", "клауде кодекс", "клод кодекс"] {
                spellings[sound(alias), default: []].insert("Claude, Codex")
                if !hasCyrillic(alias) { latinAliases.insert(compact(alias)) }
            }
        }
        let learnedByRaw = Dictionary(grouping: learned) { Correction.key($0.raw) }
        var observations = Set<Correction>()
        var suggestions = Set<Correction>()
        let matches = word.matches(in: text, range: NSRange(text.startIndex..., in: text))
        let isRussianDictation = hasCyrillic(text)
        let dictationKey = Correction.key(text.trimmingCharacters(in: .whitespacesAndNewlines
            .union(CharacterSet(charactersIn: ".,!?…"))))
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
                let rawKey = Correction.key(spoken)
                let key = sound(spoken)
                var contextual = spellings[key] ?? []
                var nearbyMatch = false
                if contextual.isEmpty, isRussianDictation, start == index,
                   spoken.count >= 5, spoken.allSatisfy({ $0.isASCII && $0.isLetter }),
                   spoken.contains(where: \.isUppercase), contextualAliases[compact(spoken)] == nil,
                   let initial = key.first, let names = namesByInitial[initial] {
                    let nearby = Set(names.filter { missingOneLetter(in: key, comparedTo: $0.key) }.values.flatMap { $0 })
                    if nearby.count == 1, let name = nearby.first, isDistinctiveName(name) {
                        contextual = nearby
                        nearbyMatch = true
                    }
                }
                let remembered = Set(learnedByRaw[rawKey, default: []].map(\.canonical))
                if contextual.isEmpty, remembered.isEmpty, hasCyrillic(spoken) {
                    contextual = russianSpellings[Correction.key(spoken)] ?? []
                    if start < index {
                        contextual.formUnion(russianSpelledAcronyms[spelledRussianKey(spoken)] ?? [])
                    }
                }
                if !contextual.isEmpty && !remembered.isEmpty && contextual != remembered { continue }
                let choices = contextual.union(remembered)
                guard choices.count == 1, let canonical = choices.first else { continue }
                guard let boundary = Range(span, in: text) else { continue }
                let before = text[..<boundary.lowerBound]
                let after = text[boundary.upperBound...]
                if before.last.map({ "/._@-`".contains($0) }) == true
                    || after.first.map({ "/_@-`".contains($0) }) == true
                    || (after.first == "." && after.dropFirst().first?.isLetter == true) { continue }
                func neighbour(at position: Int) -> String? {
                    guard matches.indices.contains(position) else { return nil }
                    let other = matches[position].range
                    let gapStart = position < start ? NSMaxRange(other) : NSMaxRange(span)
                    let gapEnd = position < start ? span.location : other.location
                    let gap = original.substring(with: NSRange(location: gapStart, length: gapEnd - gapStart))
                    guard gap.unicodeScalars.allSatisfy(CharacterSet.whitespaces.contains) else { return nil }
                    return original.substring(with: other).lowercased()
                }
                let cyrillic = hasCyrillic(spoken)
                if remembered.isEmpty, hasCyrillic(canonical), !isRussianAcronym(canonical),
                   !canonical.allSatisfy(\.isUppercase), !canonical.contains(where: \.isWhitespace),
                   contextRussianNames[Correction.key(canonical)] == nil {
                    // A capitalized word from a window may also be an ordinary noun.
                    let nameIntroducers = ["компания", "компании", "проект", "проекта", "город", "фонд", "бренд"]
                    guard spoken.first?.isUppercase == true || neighbour(at: start - 1).map(nameIntroducers.contains) == true
                    else { continue }
                }
                let ambiguousCodex = canonical == "Codex" && ["кодекс", "кодекса"].contains(rawKey)
                if cyrillic && (ambiguousCodex || canonical == "Docker") {
                    let previous = neighbour(at: start - 1) ?? ""
                    let next = neighbour(at: index + 1) ?? ""
                    if ambiguousCodex {
                        let technicalLead = ["задач", "задачам", "задачи", "docker",
                                             "запустить", "запусти", "запускаю", "запустим",
                                             "установить", "установи"]
                        guard technicalLead.contains(previous) || ["docker", "докер"].contains(next) else { continue }
                    } else {
                        guard ["codex", "кодекс", "кодекса", "контейнер", "контейнеры", "контейнеров"]
                            .contains(previous) else { continue }
                    }
                }
                let explicitAlias = nearbyMatch || latinAliases.contains(compact(spoken)) || !remembered.isEmpty
                let isLatinName = (explicitAlias && (isRussianDictation || dictationKey == rawKey))
                    || (isRussianDictation && canonical.filter(\.isUppercase).count > 1
                        && compact(spoken) == compact(canonical))
                guard cyrillic || isLatinName else { continue }
                result.replaceCharacters(in: span, with: canonical)
                // Short everyday homonyms still need the active window. A correction
                // covering multiple tools is also only valid in its immediate context.
                let contextOnly = hasCyrillic(canonical) || ["API", "Docker", "Tribute"].contains(canonical) || ambiguousCodex
                    || (canonical == "Claude" && rawKey != "клауде")
                if !contextual.isEmpty, !nearbyMatch, remembered.isEmpty, isDistinctiveName(canonical), !contextOnly,
                   !canonical.contains(","), rawKey != Correction.key(canonical), rawKey.count >= 5 {
                    observations.insert(Correction(raw: rawKey, canonical: canonical))
                } else if nearbyMatch, remembered.isEmpty, !contextOnly {
                    suggestions.insert(Correction(raw: rawKey, canonical: canonical))
                }
                count = index - start + 1
                break
            }
            index -= count
        }
        return (result as String, observations, suggestions)
    }

    private static func isDistinctiveName(_ canonical: String) -> Bool {
        contextualAliases[compact(canonical)] != nil || canonical.split(whereSeparator: \.isWhitespace).contains {
            $0.dropFirst().contains(where: \.isUppercase) && $0.contains(where: \.isLowercase)
        }
    }

    private static func missingOneLetter(in heard: String, comparedTo name: String) -> Bool {
        guard name.count == heard.count + 1 else { return false }
        let equalPrefix = zip(heard, name).prefix { $0 == $1 }.count
        return heard.dropFirst(equalPrefix) == name.dropFirst(equalPrefix + 1)
    }

    private static func compact(_ text: String) -> String {
        text.filter { !$0.isWhitespace }.lowercased()
    }

    private static func isRussianAcronym(_ text: String) -> Bool {
        if commonRussianAcronyms.contains(text) { return true }
        return (2...6).contains(text.count) && text.allSatisfy(\.isUppercase)
            && !ordinaryRussianCaps.contains(text)
            && !text.contains(where: russianVowels.contains)
    }

    private static func canSpellRussianAcronym(_ text: String) -> Bool {
        (2...3).contains(text.count) && !ordinaryRussianCaps.contains(text)
            && text.allSatisfy { russianLetterNames[$0] != nil }
    }

    private static func spelledRussianKey(_ text: String) -> String {
        Correction.key(text).replacingOccurrences(of: "э", with: "е")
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
