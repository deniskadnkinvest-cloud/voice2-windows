import ApplicationServices
import Foundation

enum WindowContext {
    static let preferenceKey = "v2.recognition.windowContext"

    struct Capture: @unchecked Sendable {
        let terms: [String]
        let lineCount: Int?
        let terminal: CmuxContext.Target?
        // AX elements are references to a specific remote UI element.
        fileprivate let window: AXUIElement?

        func matchesFocusedWindow(processID: pid_t) -> Bool {
            guard let window else { return terminal != nil }
            guard let focused = WindowContext.focusedWindow(processID: processID) else { return false }
            return CFEqual(window, focused)
        }

        func matchesDestination(processID: pid_t) async -> Bool {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    let matchesWindow = self.matchesFocusedWindow(processID: processID)
                    let matchesTerminal = self.terminal.map { CmuxContext.focusedTerminal() == $0 } ?? true
                    continuation.resume(returning: matchesWindow && matchesTerminal)
                }
            }
        }
    }

    static func capture(processID: pid_t, bundleIdentifier: String?) async -> Capture? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                if bundleIdentifier == CmuxContext.bundleIdentifier {
                    let window = focusedWindow(processID: processID)
                    let capture = CmuxContext.capture().map {
                        Capture(terms: $0.terms, lineCount: $0.lineCount, terminal: $0.target, window: window)
                    }
                    continuation.resume(returning: capture)
                } else {
                    continuation.resume(returning: readAccessibleWindow(processID: processID))
                }
            }
        }
    }

    private static func focusedWindow(processID: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(processID)
        AXUIElementSetMessagingTimeout(app, 0.075)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func readAccessibleWindow(processID: pid_t) -> Capture? {
        guard AXIsProcessTrusted() else { return nil }
        let application = AXUIElementCreateApplication(processID)
        let deadline = DispatchTime.now() + .milliseconds(500)

        func attribute(_ name: String, of element: AXUIElement) -> CFTypeRef? {
            guard DispatchTime.now() < deadline else { return nil }
            AXUIElementSetMessagingTimeout(element, 0.075)
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
        }

        func axElement(_ value: CFTypeRef?) -> AXUIElement? {
            guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
            return (value as! AXUIElement)
        }

        guard let window = axElement(attribute(kAXFocusedWindowAttribute, of: application)) else { return nil }
        var visibleText: [String] = []

        func add(_ text: String?) {
            guard let text, !text.isEmpty, visibleText.count < 48 else { return }
            visibleText.append(String(text.suffix(2_000)))
        }

        func isProtected(_ element: AXUIElement) -> Bool {
            attribute("AXProtectedContent", of: element) as? Bool == true
                || attribute(kAXSubroleAttribute, of: element) as? String == "AXSecureTextField"
        }

        func collect(_ element: AXUIElement) {
            guard let role = attribute(kAXRoleAttribute, of: element) as? String else { return }
            switch role {
            case kAXTextFieldRole, kAXTextAreaRole:
                add(attribute(kAXSelectedTextAttribute, of: element) as? String)
                if let range = attribute(kAXVisibleCharacterRangeAttribute, of: element) {
                    var visible: CFTypeRef?
                    if DispatchTime.now() < deadline,
                       AXUIElementCopyParameterizedAttributeValue(element, kAXStringForRangeParameterizedAttribute as CFString,
                                                                  range, &visible) == .success {
                        add(visible as? String)
                    }
                } else if role == kAXTextFieldRole {
                    add(attribute(kAXValueAttribute, of: element) as? String)
                }
            case kAXStaticTextRole:
                add(attribute(kAXValueAttribute, of: element) as? String
                    ?? attribute(kAXTitleAttribute, of: element) as? String)
            default:
                break
            }
        }

        var visited = Set<AXUIElement>()
        if let focused = axElement(attribute(kAXFocusedUIElementAttribute, of: application)) {
            var ancestor: AXUIElement? = focused
            for _ in 0..<12 {
                guard let current = ancestor, DispatchTime.now() < deadline else { break }
                if isProtected(current) { return nil }
                if CFEqual(current, window) {
                    collect(focused)
                    visited.insert(focused)
                    break
                }
                ancestor = axElement(attribute(kAXParentAttribute, of: current))
            }
        }

        var pending = [window]
        while let element = pending.popLast(), visited.count < 72, DispatchTime.now() < deadline {
            guard visited.insert(element).inserted, !isProtected(element) else { continue }
            collect(element)
            let children = (attribute(kAXVisibleChildrenAttribute, of: element) as? [AXUIElement])
                ?? (attribute(kAXChildrenAttribute, of: element) as? [AXUIElement])
                ?? []
            pending.append(contentsOf: children.suffix(24))
        }

        // Recheck the window with its own short timeout after the traversal.
        AXUIElementSetMessagingTimeout(application, 0.075)
        var current: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application, kAXFocusedWindowAttribute as CFString, &current) == .success,
              let current = axElement(current), CFEqual(window, current),
              !visibleText.isEmpty else { return nil }

        let text = visibleText.reversed().joined(separator: "\n")
        return Capture(terms: CmuxContext.terms(in: text), lineCount: nil, terminal: nil, window: window)
    }
}
