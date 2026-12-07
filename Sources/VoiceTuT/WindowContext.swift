import ApplicationServices
import Carbon
import Foundation

enum WindowContext {
    static let preferenceKey = "v2.recognition.windowContext"

    struct Capture: @unchecked Sendable {
        let terms: [String]
        let lineCount: Int?
        let terminal: CmuxContext.Target?
        let imageWindowTitle: String?
        fileprivate let browserTab: AXUIElement?
        // AX elements are references to a specific remote UI element.
        fileprivate let window: AXUIElement?

        func matchesFocusedWindow(processID: pid_t) -> Bool {
            guard let window else { return terminal != nil }
            guard let focused = WindowContext.focusedWindow(processID: processID) else { return false }
            guard CFEqual(window, focused) else { return false }
            if let imageWindowTitle, let browserTab {
                return WindowContext.allowsChromeCapture(processID: processID)
                    && WindowContext.matchesBrowserTab(browserTab, in: focused, title: imageWindowTitle)
            }
            return true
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
        if bundleIdentifier == ChromeWindowContext.bundleIdentifier,
           UserDefaults.standard.bool(forKey: ChromeWindowContext.preferenceKey),
           let visual = await readChromeWindow(processID: processID) {
            return visual
        }
        guard !Task.isCancelled else { return nil }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                if bundleIdentifier == CmuxContext.bundleIdentifier {
                    let window = focusedWindow(processID: processID)
                    let capture = CmuxContext.capture().map {
                        Capture(terms: $0.terms, lineCount: $0.lineCount, terminal: $0.target, imageWindowTitle: nil, browserTab: nil, window: window)
                    }
                    continuation.resume(returning: capture)
                } else {
                    continuation.resume(returning: readAccessibleWindow(processID: processID))
                }
            }
        }
    }

    private static func attribute(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        AXUIElementSetMessagingTimeout(element, 0.075)
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private static func selectedBrowserTab(in window: AXUIElement) -> AXUIElement? {
        let deadline = DispatchTime.now() + .milliseconds(150)
        var pending = [window]
        var index = 0
        while index < pending.count, index < 32, DispatchTime.now() < deadline {
            let element = pending[index]
            index += 1
            switch attribute(kAXRoleAttribute, of: element) as? String {
            case kAXTabGroupRole:
                let tabs = attribute(kAXChildrenAttribute, of: element) as? [AXUIElement] ?? []
                return tabs.prefix(80).first {
                    DispatchTime.now() < deadline
                        && attribute(kAXRoleAttribute, of: $0) as? String == kAXRadioButtonRole
                        && (attribute(kAXValueAttribute, of: $0) as? Bool == true)
                }
            case kAXWindowRole, kAXGroupRole, "AXSplitGroup":
                let children = attribute(kAXChildrenAttribute, of: element) as? [AXUIElement] ?? []
                pending.append(contentsOf: children.prefix(24))
            default:
                continue
            }
        }
        return nil
    }

    private static func matchesBrowserTab(_ tab: AXUIElement, in window: AXUIElement, title: String) -> Bool {
        guard attribute(kAXTitleAttribute, of: window) as? String == title,
              let selected = selectedBrowserTab(in: window) else { return false }
        return CFEqual(tab, selected)
    }

    private static func allowsChromeCapture(processID: pid_t) -> Bool {
        guard !IsSecureEventInputEnabled() else { return false }
        let app = AXUIElementCreateApplication(processID)
        guard let value = attribute(kAXFocusedUIElementAttribute, of: app),
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return true }
        let focused = value as! AXUIElement
        return attribute("AXProtectedContent", of: focused) as? Bool != true
            && attribute(kAXSubroleAttribute, of: focused) as? String != "AXSecureTextField"
    }

    private static func readChromeWindow(processID: pid_t) async -> Capture? {
        guard CGPreflightScreenCaptureAccess(), AXIsProcessTrusted(), allowsChromeCapture(processID: processID),
              let window = focusedWindow(processID: processID),
              let tab = selectedBrowserTab(in: window),
              let title = attribute(kAXTitleAttribute, of: window) as? String,
              !title.isEmpty, !title.localizedCaseInsensitiveContains("incognito"),
              !title.localizedCaseInsensitiveContains("инкогнито"),
              let rawPosition = attribute(kAXPositionAttribute, of: window),
              let rawSize = attribute(kAXSizeAttribute, of: window),
              CFGetTypeID(rawPosition) == AXValueGetTypeID(), CFGetTypeID(rawSize) == AXValueGetTypeID()
        else { return nil }
        var position = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(rawPosition as! AXValue, .cgPoint, &position),
              AXValueGetValue(rawSize as! AXValue, .cgSize, &size),
              size.width > 0, size.height > 0 else { return nil }
        let terms = await ChromeWindowContext.readTerms(processID: processID, frame: CGRect(origin: position, size: size)) {
            guard allowsChromeCapture(processID: processID),
                  let current = focusedWindow(processID: processID), CFEqual(window, current) else { return false }
            return matchesBrowserTab(tab, in: current, title: title)
        }
        guard !terms.isEmpty, !Task.isCancelled else { return nil }
        return Capture(terms: terms, lineCount: nil, terminal: nil, imageWindowTitle: title, browserTab: tab, window: window)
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
        return Capture(terms: CmuxContext.terms(in: text), lineCount: nil, terminal: nil, imageWindowTitle: nil, browserTab: nil, window: window)
    }
}
