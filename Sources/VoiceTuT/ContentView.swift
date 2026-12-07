import CoreGraphics
import SwiftUI
import AppKit

struct ContentView: View {
    var body: some View {
        MainView()
            .frame(minWidth: 650, idealWidth: 900, minHeight: 490, idealHeight: 680)
            .preferredColorScheme(.dark)
            .tint(PlanetTheme.accent)
    }
}

struct MainView: View {
    private enum Page: CaseIterable {
        case dictation, history, vocabulary, settings

        var title: String {
            switch self {
            case .dictation: "Диктовка"
            case .history: "История"
            case .vocabulary: "Словарь"
            case .settings: "Настройки"
            }
        }

        var icon: String {
            switch self {
            case .dictation: "mic"
            case .history: "clock"
            case .vocabulary: "text.book.closed"
            case .settings: "gearshape"
            }
        }
    }

    @ObservedObject private var app = AppState.shared
    @ObservedObject private var models = ModelManager.shared
    @ObservedObject private var pill = Pill.shared.state
    @State private var page: Page = .dictation
    @State private var confirmsHistoryClear = false
    @AppStorage(PillView.opacityPreferenceKey) private var indicatorOpacity = 1.0

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle().fill(PlanetTheme.edge).frame(width: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(page.title)
                        .font(.system(size: 30, weight: .semibold))
                        .tracking(-0.7)
                        .accessibilityAddTraits(.isHeader)

                    switch page {
                    case .dictation:
                        dashboard
                    case .history:
                        historySection.planetCard()
                    case .vocabulary:
                        VocabularySection().planetCard()
                        CandidatesSection().planetCard()
                    case .settings:
                        settingsSection.planetCard()
                        MicrophoneSection().planetCard()
                        ModelSection().planetCard()
                        permSection.planetCard()
                        PolishSection().planetCard()
                        logSection.planetCard()
                    }
                }
                .padding(24)
                .frame(maxWidth: 1020)
                .frame(maxWidth: .infinity)
            }
            .id(page)
        }
        .foregroundStyle(PlanetTheme.ink)
        .background(PlanetTheme.canvas)
        .sheet(item: $editingEntry) { entry in
            EditHistorySheet(entry: entry) { editingEntry = nil }
                .frame(width: 460, height: 320)
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                if let icon = PlanetTheme.icon {
                    Image(nsImage: icon)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 32, height: 32)
                        .accessibilityHidden(true)
                }
                Text("VoiceTuT").font(.system(size: 17, weight: .semibold))
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 13)

            ForEach(Page.allCases, id: \.self) { item in
                Button { page = item } label: {
                    Label(item.title, systemImage: item.icon)
                        .font(.system(size: 13, weight: page == item ? .semibold : .medium))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .foregroundStyle(page == item ? PlanetTheme.accent : PlanetTheme.muted)
                        .background(page == item ? PlanetTheme.accent.opacity(0.13) : .clear,
                                    in: RoundedRectangle(cornerRadius: 9))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(page == item ? .isSelected : [])
            }
            Spacer()
        }
        .padding(12)
        .padding(.top, 10)
        .frame(width: 174)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(PlanetTheme.sidebar)
    }

    private var dashboard: some View {
        VStack(alignment: .leading, spacing: 13) {
            dictationCard
            HStack(spacing: 12) {
                shortcutCard("Распознавание", value: activeEngine, icon: "waveform")
                shortcutCard("Клавиша диктовки", value: app.hotkeyKey.rawValue, icon: "command")
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Недавние диктовки").font(.system(size: 14, weight: .semibold))
                    Spacer()
                    Button("Вся история") { page = .history }
                        .buttonStyle(.plain)
                        .foregroundStyle(PlanetTheme.accent)
                }
                if let entry = app.history.first {
                    historyRow(entry)
                } else {
                    Text("Здесь появится первая диктовка.")
                        .foregroundStyle(PlanetTheme.muted)
                        .font(.callout)
                }
            }
            .planetCard()
        }
    }

    private var activeEngine: String {
        if models.recognitionEngine == .tinyASR && StreamingRecognition.isInstalled { return "TinyASR" }
        switch models.currentModel {
        case .small: return "Whisper Small"
        case .largeV3Turbo: return "Whisper Turbo"
        case .largeV3: return "Whisper Large"
        }
    }

    private var dictationCard: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 12) {
                Text(dictationTitle)
                    .font(.system(size: 35, weight: .semibold))
                    .tracking(-1.1)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(dictationMessage)
                    .font(.callout)
                    .foregroundStyle(PlanetTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                if app.micOK {
                    HoldButton(isDown: app.isRecording,
                               onPress: { Task { @MainActor in app.startRecording() } },
                               onRelease: { Task { @MainActor in app.stopRecording() } })
                        .frame(width: 210, height: 40)
                        .accessibilityLabel("Удерживай для диктовки")
                } else {
                    Button("Выдать доступ к микрофону") {
                        Task { await app.requestMic() }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            PillView(state: pill)
                .padding(.trailing, 9)
        }
        .padding(25)
        .frame(minHeight: 270)
        .background {
            GeometryReader { proxy in
                ZStack(alignment: .trailing) {
                    PlanetTheme.canvas
                    if let illustration = PlanetTheme.illustration {
                        Image(nsImage: illustration)
                            .resizable()
                            .scaledToFill()
                            .frame(width: proxy.size.width * 0.79, height: proxy.size.height)
                            .clipped()
                    }
                    LinearGradient(stops: [
                        .init(color: PlanetTheme.canvas, location: 0),
                        .init(color: PlanetTheme.canvas.opacity(0.93), location: 0.25),
                        .init(color: PlanetTheme.canvas.opacity(0.13), location: 0.82)
                    ], startPoint: .leading, endPoint: .trailing)
                }
            }
            .accessibilityHidden(true)
        }
        .clipShape(RoundedRectangle(cornerRadius: 19))
        .overlay {
            RoundedRectangle(cornerRadius: 19).strokeBorder(PlanetTheme.edge, lineWidth: 1)
                .allowsHitTesting(false)
        }
    }

    private var dictationTitle: String {
        if !app.micOK { return "Нужен микрофон" }
        if app.isRecording { return "Идёт запись" }
        switch pill.phase {
        case .transcribing: return "Распознаём речь"
        case .done: return "Диктовка готова"
        case .error: return "Не удалось распознать"
        default: return "Готов к диктовке"
        }
    }

    private var dictationMessage: String {
        if !app.micOK { return "Разреши VoiceTuT использовать микрофон для диктовки." }
        switch pill.phase {
        case .recording(let seconds): return "Запись · \(seconds) с"
        case .error(let message): return message
        default: return "Удерживай \(app.hotkeyKey.rawValue), пока говоришь."
        }
    }

    private func shortcutCard(_ label: String, value: String, icon: String) -> some View {
        Button { page = .settings } label: {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .foregroundStyle(PlanetTheme.accent)
                    .frame(width: 30, height: 30)
                    .background(PlanetTheme.accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 3) {
                    Text(label).font(.caption).foregroundStyle(PlanetTheme.muted)
                    Text(value).font(.callout.weight(.semibold))
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(PlanetTheme.muted)
            }
            .planetCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Permissions

    var permSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Разрешения").font(.system(size: 14, weight: .semibold))
                Spacer()
                Button("Проверить разрешения") {
                    Task { await app.refreshPermissions(forced: true) }
                }
                .controlSize(.small)
            }

            HStack(spacing: 28) {
                badge("Микрофон", ok: app.micOK)
                badge("Accessibility", ok: app.axOK)
                badge("Хоткей", ok: app.hotkeyOK)
            }

            if !app.micOK {
                Button("Выдать доступ к микрофону") {
                    Task { await app.requestMic() }
                }
                .buttonStyle(.borderedProminent).controlSize(.small)
            }

            if !app.axOK {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Accessibility нужен для вставки текста в другие приложения.")
                        .font(.system(size: 10, weight: .semibold)).foregroundColor(.orange)
                    Text("Настройки → Конфиденциальность → Универсальный доступ → + → VoiceTuT")
                        .font(.system(size: 10)).foregroundColor(.secondary)
                    Button("Открыть настройки") { app.openAccessibility() }
                        .buttonStyle(.borderedProminent).controlSize(.mini)
                }
                .padding(8).background(Color.orange.opacity(0.1)).cornerRadius(6)
            }

            if !app.hotkeyOK {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Настройки → Конфиденциальность → Мониторинг ввода → + → VoiceTuT")
                        .font(.system(size: 10)).foregroundColor(.secondary)
                    HStack(spacing: 8) {
                        Button("Открыть настройки") { app.openInputMonitoring() }
                            .buttonStyle(.plain).controlSize(.mini).foregroundColor(.accentColor)
                        Button("Готово — перезапустить хоткей") { app.restartHotkey() }
                            .buttonStyle(.plain).controlSize(.mini).foregroundColor(.accentColor)
                    }
                }
                .padding(8).background(Color.secondary.opacity(0.06)).cornerRadius(6)
            }
        }
    }

    func badge(_ label: String, ok: Bool) -> some View {
        VStack(spacing: 3) {
            Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundColor(ok ? .green : .red).font(.system(size: 18))
            Text(label).font(.system(size: 9)).foregroundColor(.secondary)
        }
    }

    // MARK: - Settings

    var settingsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Настройки").font(.system(size: 12, weight: .semibold))

            HStack(spacing: 10) {
                Text("Кнопка хоткея:")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .frame(width: 110, alignment: .leading)

                Picker("", selection: $app.hotkeyKey) {
                    ForEach(HotkeyKey.allCases) { k in
                        Text(k.rawValue).tag(k)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(maxWidth: 200, alignment: .leading)
            }

            Text("Двойной тап хоткея = hands-free режим (запись до следующего тапа)")
                .font(.system(size: 10)).foregroundColor(.secondary)

            Divider()

            HStack {
                Slider(value: $indicatorOpacity, in: PillView.opacityRange, step: 0.05) {
                    Text("Непрозрачность индикатора")
                }
                .accessibilityValue(indicatorOpacity.formatted(.percent.precision(.fractionLength(0))))
                Text(indicatorOpacity, format: .percent.precision(.fractionLength(0)))
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 42, alignment: .trailing)
            }
            Text("Перетащи круг, чтобы переместить его.")
                .font(.system(size: 10)).foregroundColor(.secondary)

            Button("🔬 Диагностика хоткея") { app.diagnoseHotkey() }
                .buttonStyle(.plain).font(.system(size: 10)).foregroundColor(.accentColor)
        }
    }

    // MARK: - History section

    @State private var copiedHistoryID: UUID? = nil
    @State private var editingEntry: HistoryEntry? = nil

    var historySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("История диктовок").font(.system(size: 12, weight: .semibold))
                Spacer()
                if copiedHistoryID != nil {
                    Text("скопировано ✓")
                        .font(.system(size: 10)).foregroundColor(.green)
                        .transition(.opacity)
                }
                if !app.history.isEmpty {
                    Button("Очистить") { confirmsHistoryClear = true }
                        .buttonStyle(.plain).font(.system(size: 10)).foregroundColor(.secondary)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: copiedHistoryID)
            .confirmationDialog("Очистить историю диктовок?", isPresented: $confirmsHistoryClear) {
                Button("Очистить историю", role: .destructive) { app.clearHistory() }
            }

            if app.history.isEmpty {
                Text("После первой диктовки распознанный текст появится здесь. Клик = копировать.")
                    .font(.system(size: 10)).foregroundColor(.secondary)
                    .padding(.vertical, 6)
            } else {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(app.history) { entry in
                        historyRow(entry)
                    }
                }
            }
        }
    }

    private func historyRow(_ entry: HistoryEntry) -> some View {
        let isCopied = copiedHistoryID == entry.id
        let timeStr = DateFormatter.localizedString(from: entry.timestamp, dateStyle: .none, timeStyle: .short)
        return HStack(alignment: .top, spacing: 6) {
            Text(timeStr)
                .font(.system(size: 9, design: .monospaced))
                .foregroundColor(.secondary)
                .frame(width: 36, alignment: .leading)
            Text(entry.text)
                .font(.system(size: 11))
                .foregroundColor(isCopied ? .accentColor : .primary)
                .lineLimit(page == .dictation ? 3 : nil)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { copyHistoryRow(entry) }
            Button(action: { editingEntry = entry }) {
                Image(systemName: "pencil")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
            .help("Исправить и обучить словарь")
            Button {
                copyHistoryRow(entry)
            } label: {
                Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 12))
                    .foregroundColor(isCopied ? .green : .secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isCopied ? "Скопировано" : "Скопировать диктовку")
        }
        .padding(.vertical, 3)
        .padding(.horizontal, 4)
    }

    private func copyHistoryRow(_ entry: HistoryEntry) {
        app.copyHistory(entry)
        copiedHistoryID = entry.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            if copiedHistoryID == entry.id { copiedHistoryID = nil }
        }
    }

    // MARK: - Log section

    @State private var copiedID: UUID? = nil

    var logSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Журнал событий").font(.system(size: 12, weight: .semibold))
                Spacer()
                if copiedID != nil {
                    Text("скопировано ✓")
                        .font(.system(size: 10)).foregroundColor(.green)
                        .transition(.opacity)
                }
                Button("Очистить") { app.logLines.removeAll() }
                    .buttonStyle(.plain).font(.system(size: 10)).foregroundColor(.secondary)
            }
            .animation(.easeInOut(duration: 0.2), value: copiedID)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(app.logLines) { entry in
                            Text(entry.text)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundColor(copiedID == entry.id ? .accentColor : .secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(entry.text, forType: .string)
                                    copiedID = entry.id
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                        if copiedID == entry.id { copiedID = nil }
                                    }
                                }
                        }
                    }.padding(4)
                }
                .frame(height: 140)
                .background(Color.black.opacity(0.04))
                .cornerRadius(5)
                .onChange(of: app.logLines.count) {
                    proxy.scrollTo(app.logLines.last?.id)
                }
            }
        }
    }
}

// MARK: - HoldButton: NSViewRepresentable wrapping a raw NSView

struct HoldButton: NSViewRepresentable {
    var isDown: Bool
    let onPress: () -> Void
    let onRelease: () -> Void

    func makeNSView(context: Context) -> HoldView {
        let v = HoldView()
        v.onPress = onPress
        v.onRelease = onRelease
        return v
    }

    func updateNSView(_ v: HoldView, context: Context) {
        v.onPress = onPress
        v.onRelease = onRelease
        v.isDown = isDown
        v.needsDisplay = true
    }
}

final class HoldView: NSView {
    var onPress: (() -> Void)?
    var onRelease: (() -> Void)?
    var isDown = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let bg = isDown
            ? NSColor(srgbRed: 0.94, green: 0.68, blue: 0.89, alpha: 1)
            : NSColor(srgbRed: 0.83, green: 0.75, blue: 1, alpha: 1)
        bg.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()

        let title = isDown ? "Отпусти для остановки" : "Зажми и говори"
        let attrs: [NSAttributedString.Key: Any] = [
            .foregroundColor: NSColor(srgbRed: 0.10, green: 0.07, blue: 0.17, alpha: 1),
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
        ]
        let sz = (title as NSString).size(withAttributes: attrs)
        let pt = NSPoint(x: (bounds.width - sz.width) / 2,
                         y: (bounds.height - sz.height) / 2)
        (title as NSString).draw(at: pt, withAttributes: attrs)
    }

    override func mouseDown(with event: NSEvent) {
        isDown = true; needsDisplay = true; onPress?()
    }
    override func mouseUp(with event: NSEvent) {
        isDown = false; needsDisplay = true; onRelease?()
    }
}

// MARK: - Vocabulary editor

struct VocabularySection: View {
    @ObservedObject private var vocab = Vocabulary.shared
    @State private var newCanonical = ""
    @State private var newAliases = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Словарь терминов").font(.system(size: 12, weight: .semibold))
                Spacer()
                Text("\(vocab.terms.count)")
                    .font(.system(size: 10)).foregroundColor(.secondary)
            }

            Text("Бренды, имена, продукты, которые Whisper всё время слышит неправильно. «Алиасы» — варианты, которые он выдаёт; заменяются на каноническое написание.")
                .font(.system(size: 10)).foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 6) {
                TextField("Например: Charge 5", text: $newCanonical)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))
                TextField("Алиасы через запятую: чардж 5, чарж файв", text: $newAliases)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))
                Button("+") {
                    let aliases = newAliases
                        .split(separator: ",")
                        .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                    vocab.add(canonical: newCanonical, aliases: aliases)
                    newCanonical = ""
                    newAliases = ""
                }
                .disabled(newCanonical.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .controlSize(.small)
            }

            if vocab.terms.isEmpty {
                Text("Пока пусто. Добавь термины — Whisper начнёт писать их правильно.")
                    .font(.system(size: 10)).foregroundColor(.secondary)
                    .padding(.vertical, 4)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(vocab.terms) { term in
                            HStack(alignment: .top, spacing: 6) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(term.canonical)
                                        .font(.system(size: 11, weight: .medium))
                                    let aliases = term.aliases + (term.contextAliases ?? [])
                                    if !aliases.isEmpty {
                                        Text(aliases.joined(separator: ", "))
                                            .font(.system(size: 10))
                                            .foregroundColor(.secondary)
                                            .lineLimit(2)
                                    }
                                }
                                Spacer()
                                Button(action: { vocab.remove(term) }) {
                                    Image(systemName: "trash")
                                        .font(.system(size: 10))
                                        .foregroundColor(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.vertical, 3)
                            .padding(.horizontal, 4)
                        }
                    }
                    .padding(4)
                }
                .frame(maxHeight: 130)
                .background(Color.black.opacity(0.04))
                .cornerRadius(5)
            }
        }
    }
}

// MARK: - LLM polish settings

struct PolishSection: View {
    @State private var enabled = false
    @State private var apiKey = ""
    @State private var model = "gpt-4o-mini"
    @State private var instruction = ""
    @State private var minLength: Double = 80
    @State private var saved = false

    private let modelOptions = ["gpt-4o-mini", "gpt-4o", "gpt-4.1-mini"]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Полировка текста (LLM)").font(.system(size: 12, weight: .semibold))
                Spacer()
                if saved {
                    Text("сохранено ✓").font(.system(size: 10)).foregroundColor(.green)
                }
            }

            Toggle(isOn: $enabled) {
                Text("Прогонять через GPT после Whisper")
                    .font(.system(size: 11))
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .onChange(of: enabled) { _, _ in persist() }

            Text("Расставит запятые, разобьёт на абзацы, уберёт слова-паразиты. Смысл и стиль не трогает.")
                .font(.system(size: 10)).foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 6) {
                Text("OpenAI API Key:")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .frame(width: 110, alignment: .leading)
                SecureField("sk-…", text: $apiKey)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))
                    .onSubmit { persist() }
            }

            HStack(spacing: 6) {
                Text("Модель:")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .frame(width: 110, alignment: .leading)
                Picker("", selection: $model) {
                    ForEach(modelOptions, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.menu)
                .frame(maxWidth: 200)
                .onChange(of: model) { _, _ in persist() }
            }

            HStack(spacing: 6) {
                Text("Мин. длина:")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .frame(width: 110, alignment: .leading)
                Slider(value: $minLength, in: 20...300, step: 10) { editing in
                    if !editing { persist() }
                }
                Text("\(Int(minLength)) симв.")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.secondary)
                    .frame(width: 56, alignment: .trailing)
            }

            Text("Короткие фразы не уходят в облако — остаются 100% локальными.")
                .font(.system(size: 10)).foregroundColor(.secondary)

            HStack(spacing: 8) {
                Image(systemName: "info.circle")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                Text("⇧ Shift при зажатии хоткея = эта диктовка без полировки")
                    .font(.system(size: 10)).foregroundColor(.secondary)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Дополнительная инструкция (опционально):")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                TextEditor(text: $instruction)
                    .font(.system(size: 11))
                    .frame(height: 50)
                    .padding(4)
                    .background(Color.black.opacity(0.04))
                    .cornerRadius(5)
            }

            Button("Сохранить") { persist() }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
        .onAppear(perform: load)
    }

    private func load() {
        let s = Polisher.loadSettings()
        enabled = s.enabled
        apiKey = s.apiKey
        model = s.model.isEmpty ? "gpt-4o-mini" : s.model
        instruction = s.customInstruction
        minLength = Double(s.minLength)
    }

    private func persist() {
        Polisher.saveSettings(.init(
            enabled: enabled,
            apiKey: apiKey.trimmingCharacters(in: .whitespacesAndNewlines),
            model: model,
            customInstruction: instruction,
            minLength: Int(minLength)
        ))
        saved = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            saved = false
        }
    }
}

// MARK: - Candidates section — auto-populated by Polisher

struct CandidatesSection: View {
    @ObservedObject private var vocab = Vocabulary.shared
    @State private var editingCandidate: VocabularyCandidate? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Кандидаты в словарь")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                if !vocab.candidates.isEmpty {
                    Text("\(vocab.candidates.count)")
                        .font(.system(size: 10)).foregroundColor(.secondary)
                }
            }

            Text("Polisher (и твои правки в истории) автоматически собирают сюда термины. Подтверди — попадёт в словарь, отклони — пропадёт.")
                .font(.system(size: 10)).foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if vocab.candidates.isEmpty {
                Text("Пока пусто. Подключи OpenAI ключ и продиктуй абзац — кандидаты появятся.")
                    .font(.system(size: 10)).foregroundColor(.secondary)
                    .padding(.vertical, 4)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(vocab.candidates) { c in
                            HStack(alignment: .top, spacing: 6) {
                                VStack(alignment: .leading, spacing: 1) {
                                    HStack(spacing: 6) {
                                        Text(c.canonical)
                                            .font(.system(size: 11, weight: .medium))
                                        if c.seenCount > 1 {
                                            Text("×\(c.seenCount)")
                                                .font(.system(size: 9, design: .monospaced))
                                                .foregroundColor(.secondary)
                                        }
                                    }
                                    if !c.rawForms.isEmpty {
                                        Text("слышу как: " + c.rawForms.joined(separator: ", "))
                                            .font(.system(size: 10))
                                            .foregroundColor(.secondary)
                                            .lineLimit(2)
                                    }
                                }
                                Spacer()
                                Button(action: { vocab.promote(c) }) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 14))
                                        .foregroundColor(.green)
                                }
                                .buttonStyle(.plain)
                                .help("Добавить в словарь как есть")
                                Button(action: { editingCandidate = c }) {
                                    Image(systemName: "pencil.circle")
                                        .font(.system(size: 14))
                                        .foregroundColor(.accentColor)
                                }
                                .buttonStyle(.plain)
                                .help("Поправить и добавить")
                                Button(action: { vocab.dismiss(c) }) {
                                    Image(systemName: "xmark.circle")
                                        .font(.system(size: 14))
                                        .foregroundColor(.secondary)
                                }
                                .buttonStyle(.plain)
                                .help("Отклонить")
                            }
                            .padding(.vertical, 3)
                            .padding(.horizontal, 4)
                        }
                    }
                    .padding(4)
                }
                .frame(maxHeight: 150)
                .background(Color.black.opacity(0.04))
                .cornerRadius(5)
            }
        }
        .sheet(item: $editingCandidate) { c in
            EditCandidateSheet(candidate: c) { editingCandidate = nil }
                .frame(width: 460)
        }
    }
}

// MARK: - Edit candidate sheet — правка перед добавлением в словарь

struct EditCandidateSheet: View {
    let candidate: VocabularyCandidate
    let onClose: () -> Void

    @State private var canonical: String
    @State private var aliasesText: String

    init(candidate: VocabularyCandidate, onClose: @escaping () -> Void) {
        self.candidate = candidate
        self.onClose = onClose
        _canonical = State(initialValue: candidate.canonical)
        _aliasesText = State(initialValue: candidate.rawForms.joined(separator: ", "))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Поправить термин перед добавлением")
                .font(.system(size: 13, weight: .semibold))

            VStack(alignment: .leading, spacing: 4) {
                Text("Канон — как должно быть написано:")
                    .font(.system(size: 10)).foregroundColor(.secondary)
                TextField("Charge 5 / Telegram-чат / SwiftUI", text: $canonical)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Алиасы — что Whisper слышит (через запятую):")
                    .font(.system(size: 10)).foregroundColor(.secondary)
                TextField("чардж 5, telegram fcl, свифтюай", text: $aliasesText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                if !candidate.rawForms.isEmpty {
                    Text("Изначально: " + candidate.rawForms.joined(separator: ", "))
                        .font(.system(size: 10)).foregroundColor(.secondary)
                }
            }

            Text("Алиасы — это то, как ты обычно произносишь или как звучит в твоей речи. Они заменяются на «канон» на выходе.")
                .font(.system(size: 10)).foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button("Отмена") { onClose() }
                    .keyboardShortcut(.cancelAction)
                Button("Добавить в словарь") {
                    let canon = canonical.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !canon.isEmpty else { return }
                    let aliases = aliasesText
                        .split(separator: ",")
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                    Vocabulary.shared.promoteEdited(candidate, canonical: canon, aliases: aliases)
                    onClose()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(canonical.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(16)
    }
}

// MARK: - History edit sheet — learns from user corrections

struct EditHistorySheet: View {
    let entry: HistoryEntry
    let onClose: () -> Void

    @State private var edited: String

    init(entry: HistoryEntry, onClose: @escaping () -> Void) {
        self.entry = entry
        self.onClose = onClose
        _edited = State(initialValue: entry.text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Исправить и обучить словарь")
                .font(.system(size: 13, weight: .semibold))

            Text("Оригинал:")
                .font(.system(size: 10)).foregroundColor(.secondary)
            ScrollView {
                Text(entry.text)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
            }
            .frame(height: 60)
            .background(Color.black.opacity(0.04))
            .cornerRadius(5)

            Text("Правка:")
                .font(.system(size: 10)).foregroundColor(.secondary)
            TextEditor(text: $edited)
                .font(.system(size: 11))
                .padding(4)
                .background(Color.black.opacity(0.04))
                .cornerRadius(5)
                .frame(minHeight: 100)

            Text("Изменённые слова автоматически попадут в «Кандидаты в словарь» — там подтвердишь.")
                .font(.system(size: 10)).foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button("Отмена") { onClose() }
                    .keyboardShortcut(.cancelAction)
                Button("Сохранить и обучить") {
                    AppState.shared.editHistory(id: entry.id, original: entry.text, edited: edited)
                    onClose()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
    }
}

// MARK: - Speech recognition settings

struct ModelSection: View {
    @ObservedObject private var manager = ModelManager.shared
    @AppStorage(WindowContext.preferenceKey) private var useWindowContext = false
    @AppStorage(Vocabulary.contextLearningKey) private var learnFromContext = true
    @AppStorage(VisualWindowContext.preferenceKey) private var visualSelection = ""
    @AppStorage(VisualWindowContext.previousChromeKey) private var previousChromeEnabled = false
    @State private var screenAccessGranted = CGPreflightScreenCaptureAccess()
    @State private var showOnboarding = false

    private var visualMode: VisualWindowContext.Mode {
        VisualWindowContext.Mode(selection: visualSelection, previousChromeEnabled: previousChromeEnabled)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Распознавание речи")
                .font(.system(size: 14, weight: .semibold))
            Picker("Движок распознавания", selection: Binding(
                get: { manager.recognitionEngine },
                set: { manager.setRecognitionEngine($0) }
            )) {
                Text("TinyASR").tag(ModelManager.RecognitionEngine.tinyASR)
                Text("Whisper").tag(ModelManager.RecognitionEngine.whisper)
            }
            .labelsHidden()
            .pickerStyle(.segmented)

            if manager.recognitionEngine == .tinyASR {
                let installed = StreamingRecognition.isInstalled
                Label(installed ? "Распознаёт во время записи" : "TinyASR недоступен",
                      systemImage: installed ? "waveform" : "exclamationmark.triangle")
                    .font(.system(size: 11))
                    .foregroundStyle(installed ? Color.secondary : Color.orange)
            } else {
                whisperModel
            }

            Divider()

            Toggle("Учитывать контекст активного окна", isOn: $useWindowContext)
                .toggleStyle(.switch)
                .controlSize(.small)
            if useWindowContext {
                Text("Перед вставкой VoiceTuT уточняет написание по тексту, доступному в этом окне. Обработка проходит на Mac.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Picker("Распознавать текст на снимке", selection: Binding(
                    get: { visualMode },
                    set: { visualSelection = $0.rawValue }
                )) {
                    Text("Выкл.").tag(VisualWindowContext.Mode.off)
                    Text("Только Chrome").tag(VisualWindowContext.Mode.chrome)
                    Text("Активное окно").tag(VisualWindowContext.Mode.allWindows)
                }
                .pickerStyle(.segmented)
                if visualMode != .off {
                    Text("VoiceTuT берёт один кадр активного окна для подсказки по написанию. Кадр и распознанный текст обрабатываются в памяти Mac.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    if !screenAccessGranted {
                        HStack {
                            Button("Разрешить доступ к экрану") {
                                screenAccessGranted = CGRequestScreenCaptureAccess()
                            }
                            Button("Открыть системные настройки") {
                                if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_ScreenCapture") {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                        }
                        .controlSize(.small)
                    }
                }
                Toggle("Автоматически пополнять словарь", isOn: $learnFromContext)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                if learnFromContext {
                    Text("После трёх совпадений в отдельных диктовках VoiceTuT запоминает вариант распознавания и использует его в других окнах.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .onAppear { screenAccessGranted = CGPreflightScreenCaptureAccess() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            screenAccessGranted = CGPreflightScreenCaptureAccess()
        }
        .sheet(isPresented: $showOnboarding) {
            OnboardingView { showOnboarding = false }
                .frame(width: 520)
        }
    }

    private var whisperModel: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Модель Whisper")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                if manager.isDownloading, let model = manager.downloadingModel {
                    Text("\(model.displayName) · \(Int(manager.downloadProgress * 100))%")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(.accentColor)
                }
            }

            HStack(alignment: .top, spacing: 10) {
                ZStack {
                    Circle()
                        .fill(manager.isModelAvailable(manager.currentModel) ? Color.green.opacity(0.18) : Color.orange.opacity(0.18))
                        .frame(width: 32, height: 32)
                    Image(systemName: manager.isModelAvailable(manager.currentModel) ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 14))
                        .foregroundColor(manager.isModelAvailable(manager.currentModel) ? .green : .orange)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(manager.currentModel.displayName)
                        .font(.system(size: 12, weight: .medium))
                    Text(manager.currentModel.summary)
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button(action: { showOnboarding = true }) {
                    Text("Сменить")
                        .font(.system(size: 10))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }

            if manager.isDownloading {
                ProgressView(value: manager.downloadProgress)
            }

            if let err = manager.downloadError {
                Text(err)
                    .font(.system(size: 10))
                    .foregroundColor(.red)
            }
        }
    }
}

// MARK: - Microphone section — выбор устройства ввода (фикс записи во время звонков)

struct MicrophoneSection: View {
    @State private var choice: String = UserDefaults.standard.string(forKey: "v2.audio.device") ?? "auto"
    @State private var devices: [AudioInputDevice] = []
    @State private var systemDefaultName: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Микрофон")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Button(action: refresh) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10))
                }
                .buttonStyle(.plain)
                .help("Обновить список устройств")
            }

            Picker("", selection: $choice) {
                Text("Авто (умный)").tag("auto")
                Text("Встроенный микрофон").tag("builtin")
                Text("Системный по умолчанию").tag("system")
                if !devices.isEmpty {
                    Divider()
                    ForEach(devices) { d in
                        Text(d.name + (d.isBluetooth ? " ᐧ BT" : "")).tag(d.uid)
                    }
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(maxWidth: 320, alignment: .leading)
            .onChange(of: choice) { _, new in
                UserDefaults.standard.set(new, forKey: "v2.audio.device")
            }

            Text(hint)
                .font(.system(size: 10)).foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear(perform: refresh)
    }

    private var hint: String {
        switch choice {
        case "auto":
            let bt = systemDefaultName.isEmpty ? "" : " Сейчас системный: \(systemDefaultName)."
            return "Берёт системный вход, но если это Bluetooth (AirPods) — переключается на встроенный микрофон. Это чинит запись во время звонков: звонок занимает AirPods, а встроенный микрофон свободен.\(bt)"
        case "builtin":
            return "Всегда пишет со встроенного микрофона MacBook. Не крадётся звонком, стабильное качество для диктовки."
        case "system":
            return "Всегда пишет с системного устройства по умолчанию. Во время звонка через AirPods запись может не работать."
        default:
            return "Пишет всегда с выбранного устройства. Если оно занято звонком — запись может быть тишиной."
        }
    }

    private func refresh() {
        devices = AudioDevices.inputDevices()
        systemDefaultName = AudioDevices.systemDefaultInput()?.name ?? ""
    }
}
