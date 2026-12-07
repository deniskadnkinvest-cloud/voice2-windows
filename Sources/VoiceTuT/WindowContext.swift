import AppKit
import ApplicationServices
import Carbon
import Foundation

enum WindowContext {
    static let preferenceKey = "v2.recognition.windowContext"

    fileprivate struct VisualDestination {
        let title: String?
        let browserTab: AXUIElement?

        func matches(processID: pid_t, window: AXUIElement) -> Bool {
            guard WindowContext.allowsVisualCapture(processID: processID),
                  WindowContext.windowTitle(window) == title else { return false }
            guard let browserTab else { return true }
            guard let selected = WindowContext.selectedBrowserTab(in: window) else { return false }
            return CFEqual(browserTab, selected)
        }
    }

    struct Capture: Sendable {
        let terms: [String]
        let lineCount: Int?
        let usesVisualText: Bool
    }

    struct Destination: @unchecked Sendable {
        let processID: pid_t
        fileprivate let window: AXUIElement?
        fileprivate let surface: CmuxContext.Target?
        fileprivate let browserTab: AXUIElement?

        func matches() async -> Bool {
            guard await WindowContext.isFrontmost(processID) else { return false }
            let sameTarget: Bool = await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    if let surface, CmuxContext.focusedSurface() != surface {
                        continuation.resume(returning: false)
                        return
                    }
                    if let window {
                        guard let focused = WindowContext.focusedWindow(processID: processID),
                              CFEqual(window, focused) else {
                            continuation.resume(returning: false)
                            return
                        }
                        if let browserTab {
                            guard let selected = WindowContext.selectedBrowserTab(in: focused),
                                  CFEqual(browserTab, selected) else {
                                continuation.resume(returning: false)
                                return
                            }
                        }
                    }
                    continuation.resume(returning: true)
                }
            }
            guard sameTarget else { return false }
            return await WindowContext.isFrontmost(processID)
        }
    }

    @MainActor
    private static func isFrontmost(_ processID: pid_t) -> Bool {
        NSWorkspace.shared.frontmostApplication?.processIdentifier == processID
    }

    static func destination(processID: pid_t, bundleIdentifier: String?) async -> Destination? {
        guard await isFrontmost(processID) else { return nil }
        let target: Destination? = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                if bundleIdentifier == CmuxContext.bundleIdentifier {
                    let destination = CmuxContext.focusedSurface().map {
                        Destination(processID: processID, window: nil, surface: $0, browserTab: nil)
                    }
                    continuation.resume(returning: destination)
                    return
                }
                guard let window = focusedWindow(processID: processID) else {
                    continuation.resume(returning: nil)
                    return
                }
                let isChrome = bundleIdentifier == VisualWindowContext.bundleIdentifier
                let browserTab = isChrome ? selectedBrowserTab(in: window) : nil
                guard !isChrome || browserTab != nil else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: Destination(processID: processID, window: window,
                                                          surface: nil, browserTab: browserTab))
            }
        }
        guard !Task.isCancelled, await isFrontmost(processID) else { return nil }
        return target
    }

    static func capture(processID: pid_t, bundleIdentifier: String?) async -> Capture? {
        guard await isFrontmost(processID) else { return nil }
        let defaults = UserDefaults.standard
        let mode = VisualWindowContext.Mode(selection: defaults.string(forKey: VisualWindowContext.preferenceKey),
                                            previousChromeEnabled: defaults.bool(forKey: VisualWindowContext.previousChromeKey))
        let allowVisual = mode.allowsCapture(in: bundleIdentifier)
        let isChrome = bundleIdentifier == VisualWindowContext.bundleIdentifier

        if allowVisual, bundleIdentifier != CmuxContext.bundleIdentifier,
           let visual = await readVisualWindow(processID: processID, isChrome: isChrome) {
            return visual
        }
        guard !Task.isCancelled else { return nil }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                if bundleIdentifier == CmuxContext.bundleIdentifier {
                    let capture = CmuxContext.capture().map {
                        Capture(terms: $0.terms, lineCount: $0.lineCount, usesVisualText: false)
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

    private static func windowTitle(_ window: AXUIElement) -> String? {
        attribute(kAXTitleAttribute, of: window) as? String
    }

    private static func allowsVisualCapture(processID: pid_t) -> Bool {
        guard !IsSecureEventInputEnabled() else { return false }
        let app = AXUIElementCreateApplication(processID)
        guard let value = attribute(kAXFocusedUIElementAttribute, of: app),
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return true }
        let focused = value as! AXUIElement
        return attribute("AXProtectedContent", of: focused) as? Bool != true
            && attribute(kAXSubroleAttribute, of: focused) as? String != "AXSecureTextField"
    }

    private static func readVisualWindow(processID: pid_t, isChrome: Bool) async -> Capture? {
        guard !Task.isCancelled, CGPreflightScreenCaptureAccess(), AXIsProcessTrusted(),
              allowsVisualCapture(processID: processID), let window = focusedWindow(processID: processID),
              let rawPosition = attribute(kAXPositionAttribute, of: window),
              let rawSize = attribute(kAXSizeAttribute, of: window),
              CFGetTypeID(rawPosition) == AXValueGetTypeID(), CFGetTypeID(rawSize) == AXValueGetTypeID()
        else { return nil }
        let title = windowTitle(window)
        var browserTab: AXUIElement?
        if isChrome {
            guard let title, !title.isEmpty, !title.localizedCaseInsensitiveContains("incognito"),
                  !title.localizedCaseInsensitiveContains("инкогнито"),
                  let selected = selectedBrowserTab(in: window) else { return nil }
            browserTab = selected
        }
        var position = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(rawPosition as! AXValue, .cgPoint, &position),
              AXValueGetValue(rawSize as! AXValue, .cgSize, &size),
              size.width > 0, size.height > 0 else { return nil }
        let destination = VisualDestination(title: title, browserTab: browserTab)
        let terms = await VisualWindowContext.readTerms(processID: processID, frame: CGRect(origin: position, size: size)) {
            guard let current = focusedWindow(processID: processID), CFEqual(window, current) else { return false }
            return destination.matches(processID: processID, window: current)
        }
        guard !terms.isEmpty, !Task.isCancelled else { return nil }
        return Capture(terms: terms, lineCount: nil, usesVisualText: true)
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
        return Capture(terms: CmuxContext.terms(in: text), lineCount: nil, usesVisualText: false)
    }
}
