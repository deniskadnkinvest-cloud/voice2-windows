import Foundation

@main
struct CmuxContextRegression {
    @MainActor
    static func main() {
        let recentScreen = "cmux OpenRouter\n" + (1...59).map { "строка \($0)" }.joined(separator: "\n")
        let terms = CmuxContext.terms(in: recentScreen)
        precondition(terms.contains("OpenRouter"))
        precondition(CmuxContext.terms(in: "cmux OpenRouter\n" + String(repeating: "строка\n", count: 120)).isEmpty)

        let transcript = "Вставить всему и посмотреть. Тени ACR, VoiceTut и open роутер. Через CMO."
        let withAliases = Vocabulary.shared.applyAliases(to: transcript)
        precondition(CmuxContext.apply(terms, to: withAliases) ==
                     "Вставить в cmux и посмотреть. TinyASR, VoiceTuT и OpenRouter. Через cmux.")
        precondition(CmuxContext.apply(terms, to: "Всему своё время. Это CMO компании.") ==
                     "Всему своё время. Это CMO компании.")
        precondition(CmuxContext.apply(terms, to: "Через CMO согласуем бюджет.") == "Через CMO согласуем бюджет.")
        precondition(CmuxContext.apply(["cmux", "CMO"], to: "Открыли cmux. Через CMO.") == "Открыли cmux. Через CMO.")
        precondition(CmuxContext.apply([], to: "open роутер.") == "open роутер.")
        let recent = CmuxContext.terms(in: "OpenRouter cmux GitHub")
        precondition(CmuxContext.apply(recent, to: "Открываю Open Router. Потом в Симукс и на гитхаб.") ==
                     "Открываю OpenRouter. Потом в cmux и на GitHub.")
        precondition(CmuxContext.apply(recent, to: "Please open router settings.") == "Please open router settings.")
        precondition(CmuxContext.apply(recent, to: "Проверить Open Routering.") == "Проверить Open Routering.")
        precondition(Vocabulary.shared.applyAliases(to: "Войс тут и тайни эй эс ар.") == "VoiceTuT и TinyASR.")
        print("cmux context window, mixed-script correction and ambiguity guards passed.")
    }
}
