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
        let chat = "Speaking Club (PR #61)\nКаналы Tribute. Платёж через WayForPay.\nКартинки со словами в Mini App."
        let chatTerms = CmuxContext.terms(in: chat)
        let chatInput = "Давай speaking club. Посмотреть трибют, есть ли wave or pay, и картинки в миниап."
        precondition(CmuxContext.apply(chatTerms, to: chatInput) ==
                     "Давай Speaking Club. Посмотреть Tribute, есть ли WayForPay, и картинки в Mini App.")
        precondition(CmuxContext.apply([], to: chatInput) == chatInput)
        let adjacentTitles = CmuxContext.terms(in: "Клуб OpenAI Speaking Club и Telegram Mini App.")
        precondition(CmuxContext.apply(adjacentTitles, to: "Давай speaking club и миниап.") ==
                     "Давай Speaking Club и Mini App.")
        precondition(CmuxContext.apply(chatTerms, to: "Speaking club and wave or pay.") == "Speaking club and wave or pay.")
        let busyChat = "WayForPay OpenRouter\n" + (1...119).map { "ToolResult\($0)" }.joined(separator: "\n")
        let busyTerms = CmuxContext.terms(in: busyChat)
        precondition(busyTerms.contains("WayForPay") && busyTerms.contains("OpenRouter"))
        precondition(CmuxContext.apply(busyTerms, to: "Смотрю в openrouter и проверяю вэй фор пэй.") ==
                     "Смотрю в OpenRouter и проверяю WayForPay.")
        precondition(CmuxContext.apply(chatTerms, to: "Обсудим спикинг клуб и трибьют.") ==
                     "Обсудим Speaking Club и Tribute.")
        let tools = CmuxContext.terms(in: """
        Неиспользуемые модели Hugging Face. Временные данные Google, Playwright, Python и macOS.
        Активные задачи Claude, Codex, Docker, проекты и документы.
        """)
        let dictatedTools = "Возьму Hugen Face и подключу Google PlayWrite. Скажи, что по задачам кодекса Докер."
        precondition(CmuxContext.apply(tools, to: dictatedTools) ==
                     "Возьму Hugging Face и подключу Google Playwright. Скажи, что по задачам Codex Docker.")
        precondition(CmuxContext.apply([], to: dictatedTools) == dictatedTools)
        precondition(CmuxContext.apply(tools, to: "I wrote a play. Ask about the codex.") ==
                     "I wrote a play. Ask about the codex.")
        let ordinaryWords = "Обсудим статьи уголовного кодекса. В порту работает докер. Контейнер. Докер разгружал судно."
        precondition(CmuxContext.apply(tools, to: ordinaryWords) == ordinaryWords)
        let command = "Запусти docker compose и проверь /opt/docker/config и /usr/bin/playwrite."
        precondition(CmuxContext.apply(tools, to: command) == command)
        print("cmux context window, mixed-script correction and ambiguity guards passed.")
    }
}
