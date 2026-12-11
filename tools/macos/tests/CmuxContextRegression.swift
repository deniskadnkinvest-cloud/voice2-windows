import Foundation

@main
struct CmuxContextRegression {
    @MainActor
    static func main() {
        let recentScreen = "cmux OpenRouter\n" + (1...59).map { "строка \($0)" }.joined(separator: "\n")
        let terms = CmuxContext.terms(in: recentScreen)
        precondition(terms.contains("OpenRouter"))
        precondition(CmuxContext.terms(in: "cmux OpenRouter\n" + String(repeating: "строка\n", count: 120)).isEmpty)

        let russianTerms = CmuxContext.terms(in: "Документы МЧС и ФНС. В обсуждении Роскомнадзор, «Новая Почта» и Алматы.")
        let russianSpeech = "Сверю эм че эс и эф эн эс в новой почте. Потом роском надзор и алматы."
        precondition(CmuxContext.apply(russianTerms, to: russianSpeech) ==
                     "Сверю МЧС и ФНС в новой почте. Потом Роскомнадзор и Алматы.")
        precondition(CmuxContext.apply(russianTerms, to: "Сверю новая почта.") == "Сверю Новая Почта.")
        precondition(CmuxContext.apply([], to: russianSpeech) == russianSpeech)
        precondition(CmuxContext.apply(russianTerms, to: "Сверю /tmp/мчс.") == "Сверю /tmp/мчс.")
        precondition(CmuxContext.apply(["МЧС", "Мчс"], to: "Это мчс.") == "Это мчс.")
        let emphasis = CmuxContext.terms(in: "Всё готово. НЕТ, ДА. ОТЧЁТ. Проект Вера.")
        precondition(CmuxContext.apply(emphasis, to: "Я сказал да и нет. Сделай отчёт. Мне нужна вера.") ==
                     "Я сказал да и нет. Сделай отчёт. Мне нужна вера.")
        precondition(CmuxContext.apply(emphasis, to: "Посмотрим проект вера.") == "Посмотрим проект Вера.")
        precondition(CmuxContext.apply(["Поля"], to: "Идите по ля.") == "Идите по ля.")
        precondition(CmuxContext.apply(["Playwright", "Плейрайт"], to: "Запусти плейрайт.") ==
                     "Запусти Playwright.")

        let cyrillicLetters = Array("БВГДЖЗКЛМНПРСТФХЦЧШЩ")
        let busyRussianWindow = "cmux Playwright\n" + (0..<118).map { index in
            "В тексте Б\(cyrillicLetters[index / cyrillicLetters.count])\(cyrillicLetters[index % cyrillicLetters.count])"
        }.joined(separator: "\n")
        let busyRussianTerms = CmuxContext.terms(in: busyRussianWindow)
        precondition(busyRussianTerms.contains("Playwright") && busyRussianTerms.count == 98)
        let before = "Проверим дом и составь новый план."
        precondition(CmuxContext.apply(CmuxContext.terms(in: "ДОМ. Новый План."), to: before) == before)
        precondition(CmuxContext.apply(["Всё"], to: "Все уже знают.") == "Все уже знают.")
        let company = CmuxContext.terms(in: "АО и ИИ")
        precondition(CmuxContext.apply(company, to: "А о погоде поговорим позже, и и всё.") ==
                     "А о погоде поговорим позже, и и всё.")
        let savedName = CmuxContext.Correction(raw: "клауде", canonical: "Claude")
        precondition(CmuxContext.apply(["Клауде"], to: "Проверь клауде.", learned: [savedName]) == "Проверь Claude.")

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
        let names = CmuxContext.terms(in: "Hugging Face, Claude, Codex, Playwright.")
        precondition(CmuxContext.apply(names, to: "Модели Haggen Face. Подписки Clot Codex или Cloud Codex.") ==
                     "Модели Hugging Face. Подписки Claude, Codex или Claude, Codex.")
        precondition(CmuxContext.apply(names, to: "Продлим клауде и обсудим CloudDocker Codex.") ==
                     "Продлим Claude и обсудим CloudDocker Codex.")
        precondition(CmuxContext.apply(names, to: "Haggen Face.") == "Hugging Face.")
        precondition(CmuxContext.resolve(names, in: "Продлим Клод и клауде.").observations ==
                     [.init(raw: "клауде", canonical: "Claude")])

        let domain = "VoiceTuT.ContextRegression.\(UUID())"
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        let repeated = "Проверим Нимбус Кит, Нимбус Кит."
        let correction = CmuxContext.resolve(["NimbusKit"], in: repeated)
        precondition(correction.text == "Проверим NimbusKit, NimbusKit." && correction.observations.count == 1)
        precondition(CmuxContext.resolve(["NimbusKit", "Nimbus Kit"], in: repeated).observations.isEmpty)
        let genericTitle = CmuxContext.resolve(["Test Plan"], in: "Проверим тест план.")
        precondition(genericTitle.text == "Проверим Test Plan." && genericTitle.observations.isEmpty)
        let vocab = Vocabulary(defaults: defaults)
        precondition(vocab.observeContext(correction.observations) == 0)
        precondition(vocab.observeContext(correction.observations) == 0 && vocab.contextAliases.isEmpty)
        let reopened = Vocabulary(defaults: defaults)
        precondition(reopened.observeContext(correction.observations) == 1)
        let persisted = Vocabulary(defaults: defaults)
        precondition(persisted.contextAliases == correction.observations.map { $0 })
        precondition(CmuxContext.apply([], to: repeated, learned: persisted.contextAliases) == correction.text)
        precondition(CmuxContext.apply(["Nimbus Kit"], to: repeated, learned: persisted.contextAliases) == repeated)
        persisted.remove(persisted.terms[0])
        for _ in 0..<3 { precondition(persisted.observeContext(correction.observations) == 0) }
        defaults.set(false, forKey: Vocabulary.contextLearningKey)
        let second: Set<CmuxContext.Correction> = [.init(raw: "хагген фейс", canonical: "Hugging Face")]
        for _ in 0..<3 { precondition(persisted.observeContext(second) == 0) }
        defaults.set(true, forKey: Vocabulary.contextLearningKey)
        let conflict: Set<CmuxContext.Correction> = [.init(raw: "хагген фейс", canonical: "HaggenFace")]
        precondition(persisted.observeContext(second) == 0 && persisted.observeContext(conflict) == 0)
        for _ in 0..<3 { precondition(persisted.observeContext(second) == 0) }
        let codexContext = CmuxContext.terms(in: "Claude и Codex.")
        let launchCodex = CmuxContext.resolve(codexContext, in: "Мне нужно запустить кодекс. Проверим кодес.")
        precondition(launchCodex.text == "Мне нужно запустить Codex. Проверим Codex.")
        precondition(launchCodex.observations == [.init(raw: "кодес", canonical: "Codex")])
        precondition(CmuxContext.apply(codexContext, to: "Открыть кодекс. Обсудить статью с Клодом.") ==
                     "Открыть кодекс. Обсудить статью с Клодом.")
        precondition(CmuxContext.apply([], to: "Мне нужно запустить кодекс.") == "Мне нужно запустить кодекс.")
        let recognitionScreen = """
        Сначала Яндекс SpeechKit, при сбое Gemini через Neokens, последним OpenAI Whisper.
        Файлы модели tinyasr лежат на сервере.
        """
        let recognitionNames = CmuxContext.terms(in: recognitionScreen)
        let mixedTranscript = "Через Gmini, через неокин. Далее OpenAI, VISPR. Тени АСР лежат на сервере."
        let vocabularyText = Vocabulary.shared.applyAliases(to: mixedTranscript)
        precondition(CmuxContext.apply(recognitionNames, to: vocabularyText) ==
                     "Через Gemini, через Neokens. Далее OpenAI, Whisper. TinyASR лежат на сервере.")
        precondition(CmuxContext.apply(recognitionNames, to: "Проверим GMini, Неокин, Okin и VISPR.") ==
                     "Проверим Gemini, Neokens, Okin и Whisper.")
        precondition(CmuxContext.apply(["Gemini", "GminiX"], to: "Проверим Gmini.") == "Проверим Gmini.")
        precondition(CmuxContext.apply(recognitionNames, to: "Проверим /opt/Gmini/bin и gmini.") ==
                     "Проверим /opt/Gmini/bin и gmini.")
        precondition(CmuxContext.apply(["NimbusKit"], to: "Проверим NimbusKt.") == "Проверим NimbusKit.")
        precondition(CmuxContext.apply(recognitionNames, to: "Check Gmini and VISPR.") == "Check Gmini and VISPR.")
        let missingLetter = CmuxContext.resolve(["Gemini"], in: "Проверим Gmini.")
        precondition(missingLetter.text == "Проверим Gemini." && missingLetter.observations.isEmpty)
        precondition(missingLetter.suggestions == [.init(raw: "gmini", canonical: "Gemini")])
        persisted.add(canonical: "Gemini", aliases: ["джемини"])
        persisted.recordCandidate(canonical: "Gemini", raw: "gmini")
        precondition(persisted.applyAliases(to: "Проверим Gmini.") == "Проверим Gmini.")
        persisted.promote(persisted.candidates[0])
        precondition(persisted.applyAliases(to: "Проверим Gmini.") == "Проверим Gemini.")
        precondition(persisted.terms.filter { $0.canonical == "Gemini" }.count == 1)
        precondition(CmuxContext.apply(["Codex"], to: "Проверим Codec для аудио.") == "Проверим Codec для аудио.")
        let browserTerms = CmuxContext.terms(in: "Домашняя генерация на Qwen4. Роскомнадзор с inbox.eu, тест на RTX 3080.")
        let browserVoice = "Что касается QN4? Роскомнадзор с инбокс EU. Бэчмарк на RTX 3080."
        precondition(CmuxContext.apply(browserTerms, to: browserVoice) ==
                     "Что касается Qwen4? Роскомнадзор с inbox.eu. Бэчмарк на RTX 3080.")
        precondition(CmuxContext.apply(CmuxContext.terms(in: "модель qwen 4"), to: "Что касается QN4?") ==
                     "Что касается Qwen4?")
        precondition(CmuxContext.apply(["Qwen3"], to: "Что касается QN4?") == "Что касается QN4?")
        precondition(CmuxContext.apply(browserTerms, to: "Путь /opt/QN4/bin.") == "Путь /opt/QN4/bin.")
        print("cmux context window, mixed-script correction and ambiguity guards passed.")
    }
}
