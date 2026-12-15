import Foundation

@main
struct WhisperReviewRegression {
    static func main() async {
        let original = "Я отправлю письмо завтра."
        let alternative = "Я отправлю важное письмо завтра."
        let review = WhisperComparison.compare(original: original, alternative: alternative)
        expect(review.changes.map(\.suggestion) == ["важное"], "finds omission in the middle")
        expect(review.applying([0], to: original) == alternative, "inserts at the correct offset")

        let unicode = "📝 Все идёт по плану."
        let different = "📝 Всё идёт по новому плану."
        let unicodeReview = WhisperComparison.compare(original: unicode, alternative: different)
        expect(unicodeReview.changes.count == 2, "Unicode and е/ё corrections")
        expect(unicodeReview.applying([0, 1], to: unicode) == different, "combined edits preserve UTF-16 offsets")
        let afterBoundary = "Готово. Следующее."
        let heard = "Готово точно. Следующее."
        let boundary = WhisperComparison.compare(original: afterBoundary, alternative: heard)
        expect(boundary.applying([0], to: afterBoundary) == heard, "insertion stays before the sentence boundary")
        expect(WhisperComparison.compare(original: "Да, конечно!", alternative: "да конечно").changes.isEmpty,
               "ignores case and punctuation")
        let noSpace = "Да,мама"
        let spoken = "Да, ну мама"
        expect(WhisperComparison.compare(original: noSpace, alternative: spoken)
               .applying([0], to: noSpace) == spoken, "adds whitespace on both sides when needed")
        let emoji = "✈️ Проверим рейс."
        let withOmission = "✈️ Проверим завтрашний рейс."
        expect(WhisperComparison.compare(original: emoji, alternative: withOmission)
               .applying([0], to: emoji) == withOmission, "ignores emoji presentation selectors")
        let supplementaryLetter = "Я вижу 𐐀."
        let withSymbol = "Я вижу символ 𐐀."
        expect(WhisperComparison.compare(original: supplementaryLetter, alternative: withSymbol)
               .applying([0], to: supplementaryLetter) == withSymbol, "preserves spacing before supplementary letters")
        let keep = "Я очень люблю чай."
        let removal = WhisperComparison.compare(original: keep, alternative: "Я люблю чай.")
        expect(removal.changes.count == 1 && removal.applying([0], to: keep) == keep,
               "shows a possible deletion without removing the original text")

        if let path = CommandLine.arguments.dropFirst().first {
            guard let runtime = WhisperReviewRuntime.installed else {
                print("Local Whisper runtime missing")
                exit(2)
            }
            let target = "Проверим оплату завтра."
            let result = await WhisperReviewJob().compare(audio: URL(fileURLWithPath: path),
                                                          original: target, runtime: runtime)
            expect(result?.changes.contains(where: { $0.suggestion.localizedCaseInsensitiveContains("письмо") }) == true,
                   "local Whisper discovers the omitted phrase in synthesized audio")
        }
        print("Whisper review regression passed")
    }

    private static func expect(_ condition: Bool, _ label: String) {
        guard condition else {
            print("Failed: \(label)")
            exit(1)
        }
    }
}
