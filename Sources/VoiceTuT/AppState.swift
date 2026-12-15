import AppKit
import AVFoundation
import Combine
import OSLog

struct LogEntry: Identifiable {
    let id = UUID()
    let text: String
}

struct HistoryEntry: Identifiable, Codable {
    var id = UUID()
    var text: String
    let timestamp: Date
    var recoveryFile: UUID?
    var whisperAudio: UUID?
    var whisperComparison: WhisperComparison?
    var whisperReviewFailed: Bool?

    var audioURL: URL? { Self.audioURL(for: recoveryFile) }
    var whisperAudioURL: URL? { Self.audioURL(for: whisperAudio) }

    private static func audioURL(for id: UUID?) -> URL? {
        id.map { Recorder.recoveryDirectory.appendingPathComponent($0.uuidString + ".wav") }
    }
}

@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    @Published var isRecording = false
    @Published var micOK = false
    @Published var axOK = false
    @Published var hotkeyOK = false
    @Published private(set) var screenCaptureOK = CGPreflightScreenCaptureAccess()
    @Published var logLines: [LogEntry] = []
    @Published var history: [HistoryEntry] = []
    @Published var inFlightCount: Int = 0
    @Published private(set) var processingHistoryID: UUID?
    @Published private(set) var emptyHistoryAudio: Set<UUID> = []

    private let diagnostics = Logger(subsystem: "com.voicetut.local", category: "dictation")
    private var processingTask: Task<Void, Never>?
    private var whisperReviewTask: Task<Void, Never>?
    private var processingRecording: Recorder.Recording?
    private var contextTask: Task<WindowContext.Capture?, Never>?
    private var pasteDestinationTask: Task<WindowContext.Destination?, Never>?

    private let historyKey = "v2.history"
    private let historyLimit = 30

    // Changing this live-updates the hotkey filter — no restart needed
    @Published var hotkeyKey: HotkeyKey = .fn {
        didSet {
            hotkey.selectedKey = hotkeyKey
            UserDefaults.standard.set(hotkeyKey.rawValue, forKey: "v2.hotkeyKey")
        }
    }

    private let recorder = Recorder()
    private let hotkey   = Hotkey()
    private var timer: Timer?
    private var seconds = 0

    // Identifies the recording through the delayed paste callback.
    private var generation = 0


    private init() {
        // One-time миграция с com.voice2.local → com.voicetut.local после ренейминга.
        // Должна сработать ДО loadHistory() / Vocabulary.shared,
        // иначе все они увидят пустые значения и перезапишут пустотой.
        Self.migrateLegacyUserDefaults()

        // Wire log callback before start() so early messages reach the UI
        hotkey.logCallback = { [weak self] msg in
            Task { @MainActor [weak self] in self?.log(msg) }
        }

        hotkey.onDown = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.processingTask != nil {
                    self.hotkey.invalidateTap()
                    self.cancelProcessing(fromHotkey: true)
                } else {
                    self.startRecording()
                    if !self.isRecording { self.hotkey.invalidateTap() }
                }
            }
        }
        hotkey.onUp = { [weak self] in
            Task { @MainActor [weak self] in
                self?.log("🔑 onUp → stopRecording()")
                self?.stopRecording()
            }
        }

        loadHistory()
        importRecoveryHistory()
        emptyHistoryAudio = Set(history.compactMap { entry in
            guard let audio = entry.audioURL, FileManager.default.isReadableFile(atPath: audio.path),
                  !Recorder.hasAudioFrames(at: audio) else { return nil }
            return entry.id
        })

        whisperReviewSettingChanged()

        // Synchronous checks — run before SwiftUI renders the first frame
        // so badges are correct on launch without any flicker.
        micOK    = AVAudioApplication.shared.recordPermission == .granted
        axOK     = AXIsProcessTrusted()
        // Restore saved key (defaults to .fn on first launch)
        if let s = UserDefaults.standard.string(forKey: "v2.hotkeyKey"),
           let k = HotkeyKey(rawValue: s) { hotkeyKey = k }
        hotkey.selectedKey = hotkeyKey  // didSet skips during init — sync manually
        hotkeyOK = hotkey.start()
        log("Perms  mic:\(micOK ? "✓" : "✗")  ax:\(axOK ? "✓" : "✗")  hotkey:\(hotkeyOK ? "✓" : "✗")")

        // Poll every 2 s to pick up permissions granted after launch.
        // refreshPermissions() only logs when something actually changes.
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.refreshPermissions()
            }
        }

    }

    // MARK: - Recording

    func diagnoseHotkey() {
        log("🔬 Диагностика: нажми хоткей (\(hotkeyKey.rawValue)) — жду 10 событий")
        hotkey.diagRemaining = 10
    }

    func startRecording() {
        log("▶ startRecording() вызван (mic=\(micOK) isRec=\(isRecording) limit=\(UsageTracker.shared.isLimitReached))")
        guard !isRecording, processingTask == nil else { return }
        guard !recorder.isFinalizing else {
            Pill.shared.showError("Аудиозапись ещё закрывается")
            return
        }
        guard micOK else {
            Pill.shared.showError("Нет доступа к микрофону")
            log("❌ Нет доступа к микрофону")
            return
        }
        guard !UsageTracker.shared.isLimitReached else {
            Pill.shared.showError("Лимит 2000 слов исчерпан")
            log("🔒 Лимит free-плана исчерпан — нужна оплата")
            return
        }

        generation += 1

        guard StreamingRecognition.isInstalled else {
            Pill.shared.showError("Файлы TinyASR отсутствуют")
            log("Файлы TinyASR отсутствуют. Переустанови VoiceTuT из образа приложения.")
            return
        }
        let gen = generation
        whisperReviewTask?.cancel()
        guard recorder.start(device: { self.resolveInputDevice() }, onCaptureFailure: { [weak self] in
            Task { @MainActor in
                guard let self, self.generation == gen, self.isRecording else { return }
                self.stopRecording()
                self.hotkey.resetAfterCaptureFailure()
            }
        }) else {
            Pill.shared.showError("Ошибка аудио")
            log("❌ Не удалось запустить запись")
            scheduleWhisperReview()
            return
        }

        contextTask = nil
        if UserDefaults.standard.bool(forKey: WindowContext.preferenceKey),
           let app = NSWorkspace.shared.frontmostApplication,
           app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            let pid = app.processIdentifier
            let bundle = app.bundleIdentifier
            contextTask = Task { await WindowContext.capture(processID: pid, bundleIdentifier: bundle) }
        }

        isRecording = true
        seconds = 0
        Pill.shared.show()
        log("▶ Запись началась")
        diagnostics.notice("Recording started")

        // Таймер в .common-режиме + tolerance: счётчик секунд не замирает, даже когда
        // главный run-loop уходит в tracking-режим (перетаскивание пилюли, меню и т.п.),
        // и не штрафует CPU за идеальную точность.
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isRecording else { return }
                self.seconds += 1
                Pill.shared.update(seconds: self.seconds)
            }
        }
        t.tolerance = 0.15
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    // Treat low-level recordings as silence to avoid spurious transcriptions.
    private let silenceThreshold: Float = -35

    func stopRecording() {
        guard isRecording else { return }
        isRecording = false
        timer?.invalidate()
        timer = nil

        guard let recording = recorder.stop() else {
            Pill.shared.hide()
            scheduleWhisperReview()
            return
        }

        if let application = NSWorkspace.shared.frontmostApplication,
           application.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            let pid = application.processIdentifier
            let bundle = application.bundleIdentifier
            pasteDestinationTask = Task { await WindowContext.destination(processID: pid, bundleIdentifier: bundle) }
        }

        log("⏸ Остановлено, получаю текст…")
        Pill.shared.showTranscribing()

        guard let fileID = UUID(uuidString: recording.url.deletingPathExtension().lastPathComponent) else { return }
        let entry = HistoryEntry(text: "", timestamp: Date(), recoveryFile: fileID)
        history.insert(entry, at: 0)
        saveHistory()
        process(recording, historyID: entry.id, generation: generation)
    }

    var canRetryHistory: Bool { !isRecording && processingTask == nil }

    func retryHistory(_ id: UUID) {
        guard canRetryHistory, !emptyHistoryAudio.contains(id), let entry = history.first(where: { $0.id == id }),
              let audio = entry.audioURL, FileManager.default.isReadableFile(atPath: audio.path) else { return }
        Pill.shared.showTranscribing()
        log("Повторное распознавание из истории")
        process(recorder.recoveredRecording(from: audio), historyID: id, generation: nil)
    }

    private func process(_ recording: Recorder.Recording, historyID: UUID, generation: Int?) {
        whisperReviewTask?.cancel()
        processingHistoryID = historyID
        inFlightCount = 1
        Pill.shared.setQueueCount(inFlightCount)
        processingRecording = recording
        diagnostics.notice("Processing started")

        processingTask = Task.detached(priority: .userInitiated) {
            defer {
                Task { @MainActor in self.processingDidEnd() }
            }
            guard await recording.waitUntilFinalized() else {
                recording.cancelRecognition()
                await MainActor.run {
                    guard !Task.isCancelled else { return }
                    self.log("Аудиозапись не закрылась вовремя · файл оставлен в папке восстановления")
                    self.diagnostics.error("Audio finalization timed out")
                    Pill.shared.showError("Аудиозапись не закрылась вовремя")
                }
                return
            }
            guard !Task.isCancelled else { return }
            let peak = recording.peak
            if peak > -150 && peak < self.silenceThreshold {
                recording.cancelRecognition()
                await MainActor.run {
                    guard !Task.isCancelled else { return }
                    self.log("На записи не слышно речи · аудио доступно в истории")
                    Pill.shared.showError("Речь не распознана · аудио в истории")
                }
                return
            }
            guard let raw = await recording.transcribe(),
                  !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                guard !Task.isCancelled else { return }
                let hasAudio = Recorder.hasAudioFrames(at: recording.url)
                await MainActor.run {
                    guard !Task.isCancelled else { return }
                    if hasAudio {
                        self.log("Не удалось распознать речь · повтор доступен в истории")
                        self.diagnostics.error("TinyASR returned no transcription")
                        Pill.shared.showError("Речь не распознана · проверь историю")
                    } else {
                        if FileManager.default.isReadableFile(atPath: recording.url.path) {
                            self.emptyHistoryAudio.insert(historyID)
                        }
                        self.log("В файле записи нет звука")
                        self.diagnostics.error("Capture ended with no audio frames")
                        Pill.shared.showError("В файле записи нет звука")
                    }
                }
                return
            }
            guard !Task.isCancelled else { return }
            await MainActor.run {
                self.log("Распознавание завершено · TinyASR")
                self.diagnostics.notice("TinyASR completed")
            }
            if await self.finishJob(recognized: raw, gen: generation, historyID: historyID),
               await self.history.first(where: { $0.id == historyID })?.whisperAudio == nil {
                try? FileManager.default.removeItem(at: recording.url)
            }
        }
    }

    func cancelProcessing(fromHotkey: Bool = false) {
        guard let processingTask, !processingTask.isCancelled, let processingHistoryID,
              history.contains(where: { $0.id == processingHistoryID && $0.recoveryFile != nil }) else { return }
        processingTask.cancel()
        processingRecording?.cancelRecognition()
        Pill.shared.showError("Распознавание отменено")
        log("Распознавание отменено · повтор доступен в истории")
        if fromHotkey {
            diagnostics.notice("Processing cancelled by dictation shortcut")
        } else {
            diagnostics.notice("Processing cancelled from the menu")
        }
    }

    private func processingDidEnd() {
        inFlightCount = 0
        Pill.shared.setQueueCount(0)
        processingTask = nil
        processingRecording = nil
        processingHistoryID = nil
        contextTask?.cancel()
        contextTask = nil
        pasteDestinationTask?.cancel()
        pasteDestinationTask = nil
        diagnostics.notice("Processing ended")
        scheduleWhisperReview()
    }

    nonisolated private func awaitWithinDeadline<Result: Sendable>(
        _ task: Task<Result, Never>, seconds: Double
    ) async -> Result? {
        let gate = ResumeOnce()
        return await withCheckedContinuation { (cont: CheckedContinuation<Result?, Never>) in
            Task {
                let r = await task.value
                if await gate.claim() { cont.resume(returning: r) }
            }
            // Таймер дедлайна.
            Task {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                if await gate.claim() { cont.resume(returning: nil) }
            }
        }
    }

    private func finishJob(recognized: String, gen: Int?, historyID: UUID) async -> Bool {
        let context: WindowContext.Capture?
        if let contextTask {
            context = await awaitWithinDeadline(contextTask, seconds: 1.2) ?? nil
            if context == nil { contextTask.cancel() }
        } else {
            context = nil
        }
        guard !Task.isCancelled else { return false }
        let terms = context?.terms ?? []
        if let context {
            let source = context.lineCount.map { "cmux · \($0) строк · " }
                ?? (context.usesVisualText ? "видимый текст · " : "")
            log("Контекст окна · \(source)\(terms.count) терминов")
            diagnostics.notice("Context read: \(context.lineCount ?? 0, privacy: .public) lines, \(terms.count, privacy: .public) terms")
        } else if contextTask != nil {
            log("Контекст окна · текст недоступен")
            diagnostics.notice("Context unavailable")
        }

        let isLatest = gen == generation

        let text = Vocabulary.shared.applyAliases(to: recognized)
        let savedAliases = Vocabulary.shared.contextAliases
        let result = CmuxContext.resolve(terms, in: text, learned: savedAliases)
        let adjusted = result.text
        if adjusted != text {
            log("Написание уточнено по контексту окна")
            diagnostics.notice("Context adjusted transcription")
        }
        let clean = adjusted.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            self.log("⚠️ Пустой результат")
            if isLatest { Pill.shared.hide() }
            return false
        }

        let review = isLatest && WhisperReviewRuntime.isEnabled && WhisperReviewRuntime.installed != nil
        guard completeHistory(historyID, text: clean, review: review) else { return false }
        UsageTracker.shared.addWords(from: clean)
        let used = UsageTracker.shared.wordsThisMonth
        let limit = UsageTracker.freeLimit

        if let gen, isLatest {
            self.log("✅ \"\(String(clean.prefix(60)))\"  [\(used)/\(limit) слов]")
            Pill.shared.showResult(clean)
            await self.injectText(clean, gen: gen)
        } else {
            self.log("Текст сохранён в истории")
            Pill.shared.showResult(clean)
        }
        if !Task.isCancelled, !terms.isEmpty, context?.usesVisualText != true {
            let evidence = recognized == text ? result : CmuxContext.resolve(terms, in: recognized, learned: savedAliases)
            let learned = Vocabulary.shared.observeContext(evidence.observations)
            if UserDefaults.standard.object(forKey: Vocabulary.contextLearningKey) as? Bool != false {
                for suggestion in evidence.suggestions {
                    Vocabulary.shared.recordCandidate(canonical: suggestion.canonical, raw: suggestion.raw)
                }
            }
            if learned > 0 {
                log("Словарь пополнен по контексту · \(learned)")
                diagnostics.notice("Learned \(learned, privacy: .public) vocabulary aliases")
            }
        }
        return true
    }

    // Выбор устройства ввода по настройке `v2.audio.device`:
    //  • "auto" (дефолт) — системный вход, НО если он Bluetooth (AirPods),
    //    берём встроенный микрофон (его не крадёт звонок, и для диктовки он лучше HFP)
    //  • "builtin" — всегда встроенный
    //  • "system" — всегда системный по умолчанию (старое поведение)
    //  • "<uid>" — конкретное устройство
    // A nil device selects the system microphone without an explicit device override.
    nonisolated func resolveInputDevice() -> (AudioDeviceID?, String) {
        let choice = UserDefaults.standard.string(forKey: "v2.audio.device") ?? "auto"
        let sysDefault = AudioDevices.systemDefaultInput()

        func resolve(_ target: AudioInputDevice?, label: String) -> (AudioDeviceID?, String) {
            guard let target else { return (nil, "системный по умолчанию") }
            if let sysDefault, sysDefault.id == target.id {
                return (nil, "\(target.name) (= системный)")
            }
            return (target.id, label)
        }

        switch choice {
        case "system":
            return (nil, "системный по умолчанию")
        case "builtin":
            return resolve(AudioDevices.builtInMic(), label: AudioDevices.builtInMic()?.name ?? "встроенный")
        case "auto":
            if let sys = sysDefault, sys.isBluetooth, let b = AudioDevices.builtInMic() {
                return resolve(b, label: "\(b.name) (авто: системный \(sys.name) — Bluetooth)")
            }
            return (nil, "\(sysDefault?.name ?? "системный") (авто)")
        default:
            return resolve(AudioDevices.device(forUID: choice), label: AudioDevices.device(forUID: choice)?.name ?? "выбранное")
        }
    }

    private func injectText(_ text: String, gen: Int) async {
        let destination: WindowContext.Destination?
        if let pasteDestinationTask {
            destination = await awaitWithinDeadline(pasteDestinationTask, seconds: 1) ?? nil
        } else {
            destination = nil
        }
        guard !Task.isCancelled else { return }
        if let destination {
            let posted = await Injector.paste(text) {
                guard self.generation == gen else { return false }
                return await destination.matches()
            }
            if posted {
                diagnostics.notice("Paste shortcut sent")
            } else if !Task.isCancelled {
                Injector.copy(text)
                log("Автовставка недоступна · текст скопирован в буфер обмена")
                diagnostics.notice("Paste unavailable, copied to clipboard")
            }
        } else {
            Injector.copy(text)
            log("Текст скопирован в буфер обмена")
            diagnostics.notice("Copied to clipboard: no verified paste destination")
        }
    }

    // MARK: - Permissions

    // forced=true: always log result (used by the "Проверить" button for visible feedback).
    // forced=false: log only on change (used by the background polling timer).
    func refreshPermissions(forced: Bool = false) async {
        let newMic    = AVAudioApplication.shared.recordPermission == .granted
        let newAX     = AXIsProcessTrusted()
        let newScreen = CGPreflightScreenCaptureAccess()
        if !hotkey.isActive { _ = hotkey.start() }
        let newHotkey = hotkey.isActive

        let changed = newMic != micOK || newAX != axOK || newHotkey != hotkeyOK || newScreen != screenCaptureOK
        micOK = newMic; axOK = newAX; hotkeyOK = newHotkey
        if screenCaptureOK != newScreen { screenCaptureOK = newScreen }

        if changed || forced {
            let status = "mic:\(micOK ? "✓" : "✗")  ax:\(axOK ? "✓" : "✗")  hotkey:\(hotkeyOK ? "✓" : "✗")  screen:\(screenCaptureOK ? "✓" : "✗")"
            log(forced ? "🔄 Проверено: \(status)" : "Perms  \(status)")
        }

        if forced && !hotkeyOK {
            log("ℹ️ Хоткей: выдай доступ в Мониторинг ввода → нажми «Готово — перезапустить хоткей»")
        }
        if forced && !axOK {
            log("ℹ️ Accessibility: включи переключатель VoiceTuT в Универсальном доступе → нажми «Проверить разрешения» ещё раз")
        }
    }

    func requestMic() async {
        _ = await AVAudioApplication.requestRecordPermission()
        micOK = AVAudioApplication.shared.recordPermission == .granted
        if !micOK { log("❌ Микрофон не выдан") } else { log("✅ Микрофон выдан") }
    }

    func restartHotkey() {
        hotkey.stop()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            self.hotkeyOK = self.hotkey.start()
        }
    }

    func openAccessibility() {
        // com.apple.settings.PrivacySecurity.extension — macOS 13+ direct path.
        // Old com.apple.preference.security triggers a legacy redirect, causing 20-30s delay.
        NSWorkspace.shared.open(
            URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility")!
        )
    }

    func requestScreenCapture() {
        screenCaptureOK = CGRequestScreenCaptureAccess()
    }

    func openScreenCaptureSettings() {
        NSWorkspace.shared.open(
            URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_ScreenCapture")!
        )
    }

    func openInputMonitoring() {
        NSWorkspace.shared.open(
            URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_ListenEvent")!
        )
    }

    // MARK: - History

    private func loadHistory() {
        guard let data = UserDefaults.standard.data(forKey: historyKey),
              let decoded = try? JSONDecoder().decode([HistoryEntry].self, from: data)
        else { return }
        history = decoded
    }

    private func saveHistory() {
        guard let data = try? JSONEncoder().encode(history) else { return }
        UserDefaults.standard.set(data, forKey: historyKey)
    }

    private func importRecoveryHistory() {
        let key = "v2.history.recoveryImported"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        let keys: Set<URLResourceKey> = [.creationDateKey, .isRegularFileKey]
        let files: [URL]
        do {
            files = try FileManager.default.contentsOfDirectory(at: Recorder.recoveryDirectory,
                                                               includingPropertiesForKeys: Array(keys))
        } catch {
            return
        }
        let existing = Set(history.flatMap { [$0.recoveryFile, $0.whisperAudio].compactMap { $0 } })
        let recoveries = files.compactMap { file -> HistoryEntry? in
            guard file.pathExtension == "wav",
                  let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent),
                  !existing.contains(id),
                  let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true,
                  let audio = try? AVAudioFile(forReading: file), audio.length > 0 else { return nil }
            return HistoryEntry(text: "", timestamp: values.creationDate ?? Date(), recoveryFile: id)
        }
        if !recoveries.isEmpty {
            history = (history + recoveries).sorted { $0.timestamp > $1.timestamp }
            saveHistory()
        }
        UserDefaults.standard.set(true, forKey: key)
    }

    private func completeHistory(_ id: UUID, text: String, review: Bool) -> Bool {
        guard let index = history.firstIndex(where: { $0.id == id && $0.recoveryFile != nil }) else { return false }
        let entry = history[index]
        history[index] = HistoryEntry(id: id, text: text, timestamp: entry.timestamp,
                                      whisperAudio: review ? entry.recoveryFile : nil)
        trimHistory(keeping: id)
        saveHistory()
        return true
    }

    private func trimHistory(keeping id: UUID) {
        var remaining = historyLimit - 1
        history.removeAll { entry in
            guard entry.id != id, entry.recoveryFile == nil, entry.whisperAudio == nil else { return false }
            guard remaining > 0 else { return true }
            remaining -= 1
            return false
        }
    }

    func whisperReviewSettingChanged() {
        let enabled = WhisperReviewRuntime.isEnabled
        WhisperModelDownload.shared.update(enabled: enabled) { [weak self] in
            self?.scheduleWhisperReview()
        }
        if enabled {
            scheduleWhisperReview()
        } else {
            whisperReviewTask?.cancel()
        }
    }

    private func scheduleWhisperReview() {
        guard whisperReviewTask == nil, canRetryHistory, WhisperReviewRuntime.isEnabled,
              WhisperModelDownload.shared.isReady, let runtime = WhisperReviewRuntime.installed,
              let entry = history.last(where: { $0.whisperAudio != nil && $0.whisperReviewFailed != true }),
              let audio = entry.whisperAudioURL else { return }

        whisperReviewTask = Task { [weak self] in
            defer {
                self?.whisperReviewTask = nil
                self?.scheduleWhisperReview()
            }
            do {
                try await Task.sleep(for: .seconds(3))
            } catch {
                return
            }
            guard let self, !Task.isCancelled, self.canRetryHistory, WhisperReviewRuntime.isEnabled,
                  self.history.contains(where: { $0.id == entry.id && $0.whisperAudio == entry.whisperAudio })
            else { return }

            let result = await WhisperReviewJob().compare(audio: audio, original: entry.text, runtime: runtime)
            guard !Task.isCancelled, let index = self.history.firstIndex(where: {
                $0.id == entry.id && $0.whisperAudio == entry.whisperAudio
            }) else { return }
            if let result {
                let currentText = self.history[index].text
                let comparison = currentText == entry.text ? result
                    : WhisperComparison.compare(original: currentText, alternative: result.alternative)
                self.history[index].whisperComparison = comparison.changes.isEmpty ? nil : comparison
                self.history[index].whisperAudio = nil
                self.history[index].whisperReviewFailed = nil
                self.trimHistory(keeping: entry.id)
                self.saveHistory()
                try? FileManager.default.removeItem(at: audio)
            } else {
                self.history[index].whisperAudio = nil
                self.history[index].whisperReviewFailed = true
                self.trimHistory(keeping: entry.id)
                self.saveHistory()
                self.diagnostics.error("Local Whisper review returned no result; audio retained")
            }
        }
    }

    func clearHistory() {
        guard canRetryHistory else { return }
        whisperReviewTask?.cancel()
        let reviewFiles = history.compactMap(\.whisperAudioURL)
        history.removeAll { $0.recoveryFile == nil }
        saveHistory()
        for file in reviewFiles { try? FileManager.default.removeItem(at: file) }
    }

    func applyWhisperSuggestions(id: UUID, original: String, comparison: WhisperComparison, selected: Set<Int>) {
        guard !selected.isEmpty,
              let index = history.firstIndex(where: { $0.id == id && $0.text == original && $0.whisperComparison == comparison })
        else { return }
        let text = comparison.applying(selected, to: original).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        history[index].text = text
        let remaining = WhisperComparison.compare(original: text, alternative: comparison.alternative)
        history[index].whisperComparison = remaining.changes.isEmpty ? nil : remaining
        saveHistory()
    }

    // Explicit edits can provide candidates for the user's dictionary.
    func editHistory(id: UUID, original: String, edited: String) {
        let clean = edited.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        if let index = history.firstIndex(where: { $0.id == id }) {
            let oldText = history[index].text
            history[index].text = clean
            history[index].whisperComparison = nil
            saveHistory()
            Vocabulary.shared.learnFromEdit(original: oldText, edited: clean)
            log("✏️ История обновлена, кандидаты извлечены")
        }
    }

    func copyHistory(_ entry: HistoryEntry) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(entry.text, forType: .string)
        log("📋 Скопировано: \"\(String(entry.text.prefix(40)))\"")
    }

    // MARK: - Log

    func log(_ msg: String) {
        let ts = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
        let line = "[\(ts)] \(msg)"
        print(line)
        logLines.append(LogEntry(text: line))
        if logLines.count > 300 { logLines.removeFirst(50) }
    }

    // MARK: - Legacy migration (Voice2 → VoiceTuT)

    /// Один раз перетаскиваем все `v2.*` ключи из старого домена `com.voice2.local`
    /// в текущий (`com.voicetut.local`). Идемпотентно: помечает флагом и больше не трогает.
    static func migrateLegacyUserDefaults() {
        let migrationFlag = "v2.migration.voice2_to_voicetut"
        let std = UserDefaults.standard
        if std.bool(forKey: migrationFlag) { return }

        guard let legacy = UserDefaults(suiteName: "com.voice2.local") else {
            std.set(true, forKey: migrationFlag)
            return
        }

        // Берём только ключи нашего префикса — не таскаем чужой шум типа NSWindow геометрии.
        let all = legacy.dictionaryRepresentation()
        var copied = 0
        for (key, value) in all where key.hasPrefix("v2.") && !key.hasPrefix("v2.polish.") {
            // Не перезаписываем уже существующие значения (на случай если оператор
            // успел что-то ввести в новом домене).
            if std.object(forKey: key) == nil {
                std.set(value, forKey: key)
                copied += 1
            }
        }
        std.set(true, forKey: migrationFlag)
        print("[Migrate] copied \(copied) keys from com.voice2.local → com.voicetut.local")
    }
}

/// Allows either the background result or its deadline to resolve the continuation.
actor ResumeOnce {
    private var done = false
    func claim() -> Bool {
        if done { return false }
        done = true
        return true
    }
}
