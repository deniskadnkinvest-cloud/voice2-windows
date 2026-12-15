import Combine
import CryptoKit
import Foundation

@MainActor
final class WhisperModelDownload: ObservableObject {
    static let shared = WhisperModelDownload()
    private nonisolated static let source = URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-large-v3-turbo.bin")!
    private nonisolated static let sha256 = "1fc70f774d38eb169993ac391eea357ef47c88757ef72ee5943879b7e8e2bc69"

    @Published private(set) var isDownloading = false
    @Published private(set) var isVerifying = false
    private(set) var isReady = false
    @Published private(set) var errorMessage: String?
    private var task: Task<Void, Never>?

    func update(enabled: Bool, onReady: @escaping @MainActor () -> Void) {
        guard enabled else {
            task?.cancel()
            isReady = false
            return
        }
        guard task == nil, !isReady || !WhisperReviewRuntime.hasModel else { return }

        errorMessage = nil
        isReady = false
        isVerifying = WhisperReviewRuntime.hasModel
        isDownloading = !isVerifying
        task = Task {
            defer {
                task = nil
                isDownloading = false
                isVerifying = false
                if Task.isCancelled, WhisperReviewRuntime.isEnabled {
                    update(enabled: true, onReady: onReady)
                }
            }

            do {
                var verified = false
                if isVerifying {
                    verified = (try? await Self.sha256Digest(of: WhisperReviewRuntime.modelURL)) == Self.sha256
                }
                try Task.checkCancellation()
                if !verified {
                    isVerifying = false
                    isDownloading = true
                    let file = try await Self.validatedDownload()
                    defer { try? FileManager.default.removeItem(at: file) }
                    try Task.checkCancellation()
                    try Self.install(file)
                }
                isReady = true
                onReady()
            } catch let error as DownloadError {
                if !Task.isCancelled { errorMessage = error.message }
            } catch {
                if !Task.isCancelled {
                    errorMessage = "Не удалось скачать модель Whisper. Проверь подключение и повтори."
                }
            }
        }
    }

    private enum DownloadError: Error {
        case space, invalid
        var message: String {
            switch self {
            case .space: "Для загрузки Whisper нужно освободить минимум 1,7 ГБ."
            case .invalid: "Файл модели Whisper не прошёл проверку. Попробуй скачать его ещё раз."
            }
        }
    }

    private nonisolated static func validatedDownload() async throws -> URL {
        let files = FileManager.default
        let directory = WhisperReviewRuntime.modelDirectory
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        if let bytes = try directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage, bytes < 1_700_000_000 {
            throw DownloadError.space
        }

        let (file, response) = try await URLSession.shared.download(from: source)
        do {
            try Task.checkCancellation()
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  try file.resourceValues(forKeys: [.fileSizeKey]).fileSize == WhisperReviewRuntime.modelBytes,
                  try await sha256Digest(of: file) == sha256 else { throw DownloadError.invalid }
            return file
        } catch {
            try? files.removeItem(at: file)
            throw error
        }
    }

    private static func install(_ file: URL) throws {
        let files = FileManager.default
        let model = WhisperReviewRuntime.modelURL
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        if files.fileExists(atPath: model.path) {
            _ = try files.replaceItemAt(model, withItemAt: file, options: .usingNewMetadataOnly)
        } else {
            try files.moveItem(at: file, to: model)
        }
    }

    private nonisolated static func sha256Digest(of file: URL) async throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let block = try handle.read(upToCount: 1_048_576), !block.isEmpty {
            try Task.checkCancellation()
            hash.update(data: block)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
