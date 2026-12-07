import Cocoa

// Primary injection method: clipboard + Cmd+V.
// Works in every app without Accessibility permission.
// After paste the transcribed text stays in clipboard so the user can Cmd+V manually.

enum Injector {
    @MainActor static func paste(_ text: String, canPaste: @MainActor () async -> Bool) async {
        writeClipboard(text)
        try? await Task.sleep(nanoseconds: 50_000_000)
        guard !Task.isCancelled, await canPaste(), !Task.isCancelled else { return }
        writeClipboard(text)

        let src = CGEventSource(stateID: .hidSystemState)
        func key(_ code: CGKeyCode, down: Bool) {
            let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down)
            e?.flags = .maskCommand
            e?.post(tap: .cghidEventTap)
        }
        key(0x09, down: true)
        key(0x09, down: false)

        print("[Injector] Pasted \(text.count) chars")
    }

    private static func writeClipboard(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }
}
