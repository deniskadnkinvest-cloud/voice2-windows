import AppKit
import Combine
import SwiftUI

@MainActor
class AppDelegate: NSObject, NSApplicationDelegate {
    let updates = AppUpdates(installed: BuildInfo.version)
    private var mainWindow: NSWindow?
    private var statusItem: NSStatusItem?
    private var recordingObserver: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.applicationIconImage = PlanetTheme.icon ?? makeIcon()
        _ = AppState.shared
        _ = Pill.shared

        installStatusItem()
        updates.start()

        recordingObserver = AppState.shared.$isRecording
            .receive(on: RunLoop.main)
            .sink { [weak self] rec in self?.updateStatusIcon(recording: rec) }

        DispatchQueue.main.async { [weak self] in self?.showWindow() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return true
    }

    // MARK: - Status item (menu bar mic icon)

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "mic", accessibilityDescription: "VoiceTuT")
            button.imagePosition = .imageOnly
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        statusItem = item
    }

    private func updateStatusIcon(recording: Bool) {
        guard let button = statusItem?.button else { return }
        button.image = NSImage(
            systemSymbolName: recording ? "mic.fill" : "mic",
            accessibilityDescription: "VoiceTuT"
        )
        button.contentTintColor = recording ? .systemRed : nil
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let isRightClick = event?.type == .rightMouseUp ||
            (event?.modifierFlags.contains(.control) ?? false)

        if isRightClick {
            showStatusMenu(from: sender)
        } else {
            showWindow()
        }
    }

    private func showStatusMenu(from button: NSStatusBarButton) {
        let menu = NSMenu()
        menu.addItem(withTitle: "Открыть VoiceTuT", action: #selector(showWindow), keyEquivalent: "o")
            .target = self
        menu.addItem(NSMenuItem.separator())
        let app = AppState.shared
        let status = app.isRecording ? "● Запись…" : app.inFlightCount > 0 ? "Распознавание…" : "Готов"
        let info = NSMenuItem(title: status, action: nil, keyEquivalent: "")
        info.isEnabled = false
        menu.addItem(info)
        if app.inFlightCount > 0 {
            menu.addItem(withTitle: "Отменить распознавание", action: #selector(cancelRecognition), keyEquivalent: "")
                .target = self
        }
        menu.addItem(withTitle: "Открыть папку восстановления", action: #selector(openRecovery), keyEquivalent: "")
            .target = self
        menu.addItem(NSMenuItem.separator())
        menu.addItem(withTitle: "Выйти", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem?.menu = menu
        button.performClick(nil)
        statusItem?.menu = nil
    }

    @objc private func cancelRecognition() {
        AppState.shared.cancelProcessing()
    }

    @objc private func openRecovery() {
        let directory = Recorder.recoveryDirectory
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            NSWorkspace.shared.open(directory)
        } catch {
            AppState.shared.log("Не удалось открыть папку восстановления")
        }
    }

    func checkForUpdates() {
        let app = AppState.shared
        if !app.isRecording && app.inFlightCount == 0 {
            showWindow()
        }
        updates.checkManually()
    }

    @objc func showWindow() {
        if let w = mainWindow {
            NSApp.activate(ignoringOtherApps: true)
            w.makeKeyAndOrderFront(nil)
            w.orderFrontRegardless()
            return
        }

        let ctrl = NSHostingController(rootView: ContentView(updates: updates))
        ctrl.view.frame = NSRect(x: 0, y: 0, width: 900, height: 680)

        // Обычный NSWindow, НЕ NSPanel: у панелей особая семантика показа,
        // из-за которой окно не выходило на экран при открытии на старте
        // (создавалось, но onscreen=false). Стандартное окно показывается надёжно.
        let w = NSWindow(
            contentRect: ctrl.view.frame,
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        w.title = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "VoiceTuT"
        w.appearance = NSAppearance(named: .darkAqua)
        w.contentMinSize = NSSize(width: 650, height: 490)
        w.contentViewController = ctrl
        w.isReleasedWhenClosed = false
        w.isMovableByWindowBackground = true
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        w.hidesOnDeactivate = false
        w.center()
        mainWindow = w

        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        w.orderFrontRegardless()
    }

    private func makeIcon() -> NSImage {
        let size = CGSize(width: 512, height: 512)
        let img = NSImage(size: size)
        img.lockFocus()
        let ctx = NSGraphicsContext.current!.cgContext
        let rect = CGRect(origin: .zero, size: size)
        let path = CGPath(roundedRect: rect, cornerWidth: 115, cornerHeight: 115, transform: nil)
        ctx.addPath(path)
        ctx.setFillColor(CGColor(red: 0.10, green: 0.55, blue: 0.85, alpha: 1))
        ctx.fillPath()
        if let mic = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 280, weight: .medium)) {
            let tinted = NSImage(size: mic.size)
            tinted.lockFocus()
            NSColor.white.set()
            mic.draw(in: NSRect(origin: .zero, size: mic.size))
            tinted.unlockFocus()
            let x = (size.width - mic.size.width) / 2
            let y = (size.height - mic.size.height) / 2
            tinted.draw(at: NSPoint(x: x, y: y), from: .zero, operation: .sourceOver, fraction: 1)
        }
        img.unlockFocus()
        return img
    }
}
