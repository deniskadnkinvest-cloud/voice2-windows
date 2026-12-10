import AppKit
import SwiftUI

struct WhisperReviewSettings: View {
    @AppStorage(WhisperReviewRuntime.enabledKey) private var enabled = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Сверять диктовки с Whisper", isOn: $enabled)
                .toggleStyle(.checkbox)
                .onChange(of: enabled) { AppState.shared.whisperReviewSettingChanged() }
            Text("Проверка идёт на Mac после вставки. При новой диктовке проверка приостанавливается.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            if !enabled {
                Text("Отложенные записи останутся в очереди до повторного включения сверки.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else if WhisperReviewRuntime.installed == nil {
                Text("Для сверки нужны установленный whisper-cli и модель large-v3-turbo в папке моделей VoiceTuT.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Button("Открыть папку моделей") {
                    let folder = WhisperReviewRuntime.modelDirectory
                    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(folder)
                }
                .buttonStyle(.borderless)
            }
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
                Text("Whisper мог услышать фрагменты иначе. Выбери только те правки, которые хочешь сохранить в истории.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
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
                                            Text(text).foregroundStyle(.secondary)
                                            Text("Whisper не услышал этот фрагмент")
                                        }
                                    } else {
                                        Toggle(isOn: selection(for: index)) {
                                            VStack(alignment: .leading, spacing: 3) {
                                                if !text.isEmpty { Text(text).foregroundStyle(.secondary) }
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
