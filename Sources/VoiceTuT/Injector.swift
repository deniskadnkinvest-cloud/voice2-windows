import Cocoa

// Primary injection method: clipboard + Cmd+V.
// After paste the transcribed text stays in clipboard so the user can Cmd+V manually.

enum Injector {
    @MainActor static func paste(_ text: String, canPaste: @MainActor () async -> Bool) async -> Bool {
        try? await Task.sleep(nanoseconds: 50_000_000)
        guard !Task.isCancelled, await canPaste(), !Task.isCancelled,
              CGPreflightPostEventAccess() else { return false }
        copy(text)

        let src = CGEventSource(stateID: .hidSystemState)
        guard let down = CGEvent(keyboardEventSource: src, virtualKey: 0x09, keyDown: true),
              let up = CGEvent(keyboardEventSource: src, virtualKey: 0x09, keyDown: false) else { return false }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        return true
    }

    @MainActor static func copy(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }
}
