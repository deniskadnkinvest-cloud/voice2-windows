import Foundation

@main
struct AppUpdatesRegression {
    @MainActor
    static func main() async throws {
        let json = """
        [
            {"tag_name":"macos-2.1.9","draft":false,"assets":[{"name":"VoiceTuT-2.1.9-macos-arm64.dmg","state":"uploaded"}]},
            {"tag_name":"macos-2.1.10","draft":false,"prerelease":true,"assets":[{"name":"VoiceTuT-2.1.10-macos-arm64.dmg","state":"uploaded"}]},
            {"tag_name":"macos-3.0.0","draft":true,"assets":[{"name":"VoiceTuT-3.0.0-macos-arm64.dmg","state":"uploaded"}]},
            {"tag_name":"macos-4.0.0","draft":false,"assets":[{"name":"VoiceTuT-4.0.0-macos-arm64.dmg","state":"new"}]},
            {"tag_name":"macos-5.0.0","draft":false,"assets":[{"name":"VoiceTuT-5.0.0-macos-x86_64.dmg","state":"uploaded"}]},
            {"tag_name":"v9.0.0","draft":false,"assets":[{"name":"VoiceTuT-9.0.0-macos-arm64.dmg","state":"uploaded"}]},
            {"tag_name":"macos-10.0.0-rc.1","draft":false,"assets":[{"name":"VoiceTuT-10.0.0-rc.1-macos-arm64.dmg","state":"uploaded"}]}
        ]
        """
        let data = Data(json.utf8)
        let update = try MacRelease.newest(in: data, installed: "2.1.2")!
        precondition(update.version == "2.1.10")
        precondition(update.page.path.hasSuffix("/releases/tag/macos-2.1.10"))
        let current = try MacRelease.newest(in: data, installed: "2.1.10")
        precondition(current == nil)

        let domain = "VoiceTuT.AppUpdatesRegression.\(UUID())"
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        var calls = 0
        let manual = AppUpdates(installed: "2.1.2", defaults: defaults) { version in
            precondition(version == "2.1.2")
            calls += 1
            return update
        }
        manual.checkManually()
        manual.checkManually()
        try await waitUntil { manual.notice == .available(update) }
        precondition(calls == 1)
        manual.dismiss()

        let reopened = AppUpdates(installed: "2.1.2", defaults: defaults) { _ in
            calls += 1
            return update
        }
        reopened.start()
        try await waitUntil { calls == 2 }
        precondition(reopened.notice == nil)
        reopened.checkManually()
        try await waitUntil { reopened.notice == .available(update) }

        let upToDate = AppUpdates(installed: update.version, defaults: defaults) { _ in nil }
        upToDate.checkManually()
        try await waitUntil { upToDate.notice == .current }

        let offline = AppUpdates(installed: update.version, defaults: defaults) { _ in
            throw URLError(.notConnectedToInternet)
        }
        offline.checkManually()
        try await waitUntil { offline.notice == .failed }

        if CommandLine.arguments.contains("--live") {
            let live = try await MacRelease.fetch(installed: "2.1.1")
            precondition(live?.page.host == "github.com")
            print("Public GitHub release: \(live!.version)")
        }
        print("AppUpdates regression passed")
    }

    @MainActor
    private static func waitUntil(_ ready: () -> Bool) async throws {
        for _ in 0..<100 {
            if ready() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw URLError(.timedOut)
    }
}
