import SwiftUI

enum BuildInfo {
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    static let commit = Bundle.main.object(forInfoDictionaryKey: "VoiceTuTCommit") as? String ?? "—"
}

@main
struct VoiceTuTApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    var body: some Scene {
        Settings { EmptyView() }
            .commands {
                CommandGroup(replacing: .appInfo) {
                    Button("О VoiceTuT") {
                        NSApp.orderFrontStandardAboutPanel(options: [
                            .applicationVersion: BuildInfo.version,
                            .version: String(BuildInfo.commit.prefix(12))
                        ])
                    }
                }
                CommandGroup(after: .appInfo) {
                    Button("Проверить обновления…") {
                        delegate.checkForUpdates()
                    }
                }
            }
    }
}
