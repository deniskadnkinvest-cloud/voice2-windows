import Foundation

@main
struct StreamingRecognitionRegression {
    static func main() async {
        guard let worker = StreamingRecognition.startIfInstalled() else {
            print("Could not start test helper")
            exit(1)
        }
        let clock = ContinuousClock()
        let started = clock.now
        let result: String?
        if CommandLine.arguments.contains("--cancel") {
            let recognition = Task { await worker.finish(timeoutSeconds: 5) }
            try? await Task.sleep(for: .milliseconds(100))
            recognition.cancel()
            result = await recognition.value
        } else if CommandLine.arguments.contains("--success") {
            result = await worker.finish(timeoutSeconds: 1.5)
        } else {
            result = await worker.finish(timeoutSeconds: 0.15)
        }
        let expected = CommandLine.arguments.contains("--success") ? "test result" : nil
        guard result == expected, started.duration(to: clock.now) < .seconds(1.5) else {
            print("Recognition did not return the expected result before its deadline")
            exit(1)
        }
        print("Recognition returned promptly")
    }
}
