import AppKit
import ScreenCaptureKit
import Vision

enum VisualWindowContext {
    static let bundleIdentifier = "com.google.Chrome"
    static let preferenceKey = "v2.recognition.visualWindowContext"
    static let previousChromeKey = "v2.recognition.chromeVisibleText"

    enum Mode: String {
        case off, chrome, allWindows

        init(selection: String?, previousChromeEnabled: Bool) {
            self = selection.flatMap(Self.init(rawValue:)) ?? (previousChromeEnabled ? .chrome : .off)
        }

        func allowsCapture(in bundleIdentifier: String?) -> Bool {
            self == .allWindows || (self == .chrome && bundleIdentifier == VisualWindowContext.bundleIdentifier)
        }
    }

    static func readTerms(processID: pid_t, frame: CGRect, isCurrent: () -> Bool) async -> [String] {
        guard CGPreflightScreenCaptureAccess(), !Task.isCancelled,
              await MainActor.run(body: { NSWorkspace.shared.frontmostApplication?.processIdentifier == processID }),
              let shareable = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        else { return [] }
        let matching = shareable.windows.filter {
            $0.owningApplication?.processID == processID && $0.isOnScreen
                && abs($0.frame.minX - frame.minX) < 3 && abs($0.frame.minY - frame.minY) < 3
                && abs($0.frame.width - frame.width) < 3 && abs($0.frame.height - frame.height) < 3
        }
        guard matching.count == 1, let window = matching.first,
              !Task.isCancelled, isCurrent(),
              await MainActor.run(body: { NSWorkspace.shared.frontmostApplication?.processIdentifier == processID })
        else { return [] }
        let config = SCStreamConfiguration()
        let scale = min(2, 2500 / max(window.frame.width, window.frame.height))
        config.width = max(1, Int(window.frame.width * scale))
        config.height = max(1, Int(window.frame.height * scale))
        config.ignoreShadowsSingleWindow = true
        config.showsCursor = false
        let filter = SCContentFilter(desktopIndependentWindow: window)
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config),
              !Task.isCancelled, isCurrent() else { return [] }
        return recognizeTerms(in: image)
    }

    static func recognizeTerms(in image: CGImage) -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["ru-RU", "en-US"]
        request.usesLanguageCorrection = false
        do {
            try VNImageRequestHandler(cgImage: image).perform([request])
        } catch {
            return []
        }
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        return CmuxContext.terms(in: lines.suffix(120).joined(separator: "\n"))
    }
}
