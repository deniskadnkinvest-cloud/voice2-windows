import AppKit
import SwiftUI

struct WhisperReviewSettings: View {
    @AppStorage(WhisperReviewRuntime.enabledKey) private var enabled = true
    @ObservedObject private var download = WhisperModelDownload.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Перепроверять диктовки с Whisper", isOn: $enabled)
                .toggleStyle(.checkbox)
                .onChange(of: enabled) { AppState.shared.whisperReviewSettingChanged() }
            Group {
                Text("Whisper Large v3 Turbo проверяет запись на Mac после вставки. Модель занимает 1,6 ГБ и загружается один раз.")
                if !enabled {
                    Text("Отложенные записи останутся в очереди до повторного включения проверки.")
                } else if download.isVerifying {
                    Text("Проверяем файл модели Whisper…")
                } else if download.isDownloading {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text("Загружаем модель Whisper…")
                    }
                } else if let error = download.errorMessage {
                    Text(error)
                    Button("Повторить загрузку") { AppState.shared.whisperReviewSettingChanged() }
                        .buttonStyle(.borderless)
                }
                if enabled, WhisperReviewRuntime.executableURL == nil {
                    Text("Для запуска Whisper нужен whisper.cpp. Установи его командой brew install whisper-cpp.")
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
        }
    }
}

struct WhisperReviewSheet: View {
    let entry: HistoryEntry
    let onClose: () -> Void
    @State private var selected: Set<Int> = []

    var body: some View {
        if let comparison = entry.whisperComparison {
            VStack(alignment: .leading, spacing: 12) {
                Text("Возможные расхождения")
                    .font(.title3.weight(.semibold))
                VStack(alignment: .leading, spacing: 5) {
                    let tinyASR = Text("TinyASR").fontWeight(.semibold).foregroundColor(.orange)
                    let whisper = Text("[Whisper]").fontWeight(.semibold).foregroundColor(PlanetTheme.accent)
                    Text("\(tinyASR) — оранжевые фрагменты текста из истории")
                    Text("\(whisper) — вариант перепроверки в квадратных скобках")
                    Text("Отметь правки, которые хочешь сохранить в истории.")
                        .foregroundStyle(.secondary)
                }
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(preview(comparison))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))

                        ForEach(comparison.changes.indices, id: \.self) { index in
                            let change = comparison.changes[index]
                            let suggestion = change.suggestion
                            let original = entry.text as NSString
                            if Range(change.range, in: entry.text) != nil {
                                let text = original.substring(with: change.range)
                                HStack(alignment: .top, spacing: 8) {
                                    if suggestion.isEmpty {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(text).foregroundStyle(.orange)
                                            Text("Whisper не услышал этот фрагмент")
                                        }
                                    } else {
                                        Toggle(isOn: selection(for: index)) {
                                            VStack(alignment: .leading, spacing: 3) {
                                                if !text.isEmpty { Text(text).foregroundStyle(.orange) }
                                                Text(suggestion).foregroundStyle(PlanetTheme.accent)
                                            }
                                        }
                                        .toggleStyle(.checkbox)
                                    }
                                    Spacer()
                                    if !suggestion.isEmpty {
                                        Button("Скопировать") { Injector.copy(suggestion) }
                                            .buttonStyle(.borderless)
                                    }
                                }
                            }
                        }
                    }
                }
                HStack {
                    Spacer()
                    Button("Закрыть", action: onClose)
                        .keyboardShortcut(.cancelAction)
                    Button("Применить выбранное") {
                        AppState.shared.applyWhisperSuggestions(id: entry.id, original: entry.text,
                                                                comparison: comparison, selected: selected)
                        onClose()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(selected.isEmpty)
                }
            }
            .padding(18)
        }
    }

    private func selection(for index: Int) -> Binding<Bool> {
        Binding(get: { selected.contains(index) }, set: { active in
            if active { selected.insert(index) } else { selected.remove(index) }
        })
    }

    private func preview(_ comparison: WhisperComparison) -> AttributedString {
        let original = entry.text as NSString
        var cursor = 0
        var result = AttributedString()
        for change in comparison.changes {
            guard change.location >= cursor, Range(change.range, in: entry.text) != nil else { continue }
            result += AttributedString(original.substring(with: NSRange(location: cursor,
                                                                       length: change.location - cursor)))
            if change.length > 0 {
                var marked = AttributedString(original.substring(with: change.range))
                marked.foregroundColor = .orange
                result += marked
            }
            if !change.suggestion.isEmpty {
                var suggestion = AttributedString(" [\(change.suggestion)] ")
                suggestion.foregroundColor = PlanetTheme.accent
                result += suggestion
            }
            cursor = NSMaxRange(change.range)
        }
        result += AttributedString(original.substring(from: cursor))
        return result
    }
}
