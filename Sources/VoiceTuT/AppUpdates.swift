import Foundation
import Combine

struct MacRelease: Equatable {
    private static let repository = "deniskadnkinvest-cloud/voice2-windows"
    let version: String
    let page: URL

    private struct Entry: Decodable {
        struct Asset: Decodable {
            let name: String
            let state: String
        }

        let tag_name: String
        let draft: Bool
        let assets: [Asset]
    }

    private static func versionParts(_ version: String) -> [Int]? {
        let fields = version.split(separator: ".", omittingEmptySubsequences: false)
        guard (2...3).contains(fields.count) else { return nil }
        let parts = fields.compactMap { field -> Int? in
            guard !field.isEmpty, field.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
            return Int(field)
        }
        guard parts.count == fields.count else { return nil }
        return parts.count == 2 ? parts + [0] : parts
    }

    static func newest(in data: Data, installed: String) throws -> MacRelease? {
        guard let installedParts = versionParts(installed) else { return nil }
        let releases = try JSONDecoder().decode([Entry].self, from: data)
        var bestParts = installedParts
        var best: MacRelease?
        // Prereleases with a regular version and an installer are distributed to Mac users too.
        for release in releases where !release.draft && release.tag_name.hasPrefix("macos-") {
            let version = String(release.tag_name.dropFirst("macos-".count))
            guard let parts = versionParts(version), bestParts.lexicographicallyPrecedes(parts),
                  release.assets.contains(where: {
                      $0.state == "uploaded" && $0.name == "VoiceTuT-\(version)-macos-arm64.dmg"
                  }),
                  let page = URL(string: "https://github.com/\(repository)/releases/tag/\(release.tag_name)")
            else { continue }
            bestParts = parts
            best = MacRelease(version: version, page: page)
        }
        return best
    }

    static func fetch(installed: String) async throws -> MacRelease? {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 15
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }

        let url = URL(string: "https://api.github.com/repos/\(repository)/releases?per_page=100")!
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse, response.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        return try newest(in: data, installed: installed)
    }
}

@MainActor
final class AppUpdates: ObservableObject {
    enum Notice: Equatable {
        case available(MacRelease)
        case current
        case failed
    }

    @Published private(set) var notice: Notice?

    private let installed: String
    private let defaults: UserDefaults
    private let fetch: (String) async throws -> MacRelease?
    private let dismissedKey = "voicetut.dismissedUpdateVersion"
    private var schedule: Task<Void, Never>?
    private var checking = false
    private var requestedManually = false

    init(installed: String, defaults: UserDefaults = .standard,
         fetch: @escaping (String) async throws -> MacRelease? = MacRelease.fetch) {
        self.installed = installed
        self.defaults = defaults
        self.fetch = fetch
    }

    func start() {
        guard schedule == nil else { return }
        schedule = Task { [weak self] in
            while !Task.isCancelled {
                self?.check()
                do {
                    try await Task.sleep(for: .seconds(24 * 60 * 60))
                } catch {
                    return
                }
            }
        }
    }

    func checkManually() { check(manual: true) }

    private func check(manual: Bool = false) {
        requestedManually = requestedManually || manual
        guard !checking else { return }
        checking = true
        Task {
            defer {
                checking = false
                requestedManually = false
            }
            do {
                if let release = try await fetch(installed) {
                    if requestedManually || defaults.string(forKey: dismissedKey) != release.version {
                        notice = .available(release)
                    }
                } else if requestedManually {
                    notice = .current
                } else if case .available = notice {
                    notice = nil
                }
            } catch {
                if requestedManually { notice = .failed }
            }
        }
    }

    func dismiss() {
        if case .available(let release) = notice {
            defaults.set(release.version, forKey: dismissedKey)
        }
        notice = nil
    }

    deinit { schedule?.cancel() }
}
