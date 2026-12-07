import AppKit
import SwiftUI

// MARK: - Pill state

enum PillPhase: Equatable {
    case idle
    case recording(Int)
    case transcribing
    case done(String)
    case error(String)

    static func == (lhs: PillPhase, rhs: PillPhase) -> Bool {
        switch (lhs, rhs) {
        case (.idle, .idle), (.transcribing, .transcribing): return true
        case (.recording(let a), .recording(let b)): return a == b
        case (.done(let a), .done(let b)): return a == b
        case (.error(let a), .error(let b)): return a == b
        default: return false
        }
    }
}

final class PillState: ObservableObject {
    @MainActor @Published var phase: PillPhase = .idle
    @MainActor @Published var queueCount: Int = 0
}

// MARK: - Floating panel

enum IndicatorPreferences {
    static let diameterKey = "v2.indicator.diameter"
    static let defaultDiameter = 46.0
    static let diameterRange = 32.0...108.0
    static let dragEnabledKey = "v2.indicator.dragEnabled"

    static func validDiameter(_ value: Double) -> CGFloat {
        guard value.isFinite else { return defaultDiameter }
        return min(max(value, diameterRange.lowerBound), diameterRange.upperBound)
    }

    static var diameter: CGFloat {
        validDiameter(UserDefaults.standard.object(forKey: diameterKey) as? Double ?? defaultDiameter)
    }

    static var dragEnabled: Bool {
        UserDefaults.standard.object(forKey: dragEnabledKey) as? Bool ?? true
    }
}

private final class IndicatorPanel: NSPanel {
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, IndicatorPreferences.dragEnabled, let contentView {
            let point = contentView.convert(event.locationInWindow, from: nil)
            let bounds = contentView.bounds
            let dx = point.x - bounds.midX
            let dy = point.y - bounds.midY
            let radius = min(bounds.width, bounds.height) / 2
            if dx * dx + dy * dy <= radius * radius {
                performDrag(with: event)
                return
            }
        }
        super.sendEvent(event)
    }
}

private final class IndicatorHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class Pill: NSObject, NSWindowDelegate {
    static let shared = Pill()

    let state = PillState()
    private let panel: NSPanel
    private var hideWork: DispatchWorkItem?
    private static let positionPreferenceKey = "v2.indicator.position"

    private override init() {
        let diameter = IndicatorPreferences.diameter
        panel = IndicatorPanel(
            contentRect: NSRect(x: 0, y: 0, width: diameter, height: diameter),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        super.init()
        panel.level = .statusBar
        panel.hidesOnDeactivate = false    // stays visible when Voice2 loses focus
        panel.backgroundColor = .clear
        panel.isOpaque = false
        // hasShadow=false — иначе macOS рисует прямоугольную тень вокруг bounds панели,
        // и виден прямоугольник вокруг скруглённого pill'а. SwiftUI сам рисует тень по форме.
        panel.hasShadow = false
        panel.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .ignoresCycle,
        ]
        panel.isMovable = true
        panel.isMovableByWindowBackground = false
        panel.isReleasedWhenClosed = false

        let view = PillView(state: state, isFloating: true) { [weak self] diameter in
            self?.resize(to: diameter)
        }
        let host = IndicatorHostingView(rootView: view.preferredColorScheme(.dark))
        host.sizingOptions = []
        host.frame = panel.contentView!.bounds
        host.autoresizingMask = [.width, .height]
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = host

        restorePosition()
        panel.delegate = self

        // Пилюля персистентна: всегда на экране, в покое сворачивается в маленькую
        // точку-микрофон. Так оператор всегда видит, где она и в каком состоянии.
        panel.orderFrontRegardless()
        startKeepOnTop()
    }

    func show() {
        cancelHide()
        Task { @MainActor in self.state.phase = .recording(0) }
        // No reposition() here — preserves user's dragged location
        panel.orderFrontRegardless()
        startKeepOnTop()
    }

    func setQueueCount(_ n: Int) {
        Task { @MainActor in
            let prev = self.state.queueCount
            self.state.queueCount = max(0, n)
            // Есть фоновая задача, а пилюля в покое — поднять в transcribing,
            // чтобы оператор видел, что идёт обработка.
            if self.state.queueCount > 0, case .idle = self.state.phase {
                self.state.phase = .transcribing
                self.panel.orderFrontRegardless()
            }
            // Очередь опустела и пилюля висит в пассивном transcribing — свернуть в покой.
            if prev > 0 && self.state.queueCount == 0,
               case .transcribing = self.state.phase {
                self.hide()
            }
        }
    }

    // Periodic re-front while the panel is shown — guards against other apps'
    // high-level panels stealing the top spot.
    private var rebrigingTimer: Timer?

    private func startKeepOnTop() {
        rebrigingTimer?.invalidate()
        rebrigingTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                if self.panel.isVisible { self.panel.orderFrontRegardless() }
            }
        }
    }

    private func stopKeepOnTop() {
        rebrigingTimer?.invalidate()
        rebrigingTimer = nil
    }

    func update(seconds: Int) {
        Task { @MainActor in self.state.phase = .recording(seconds) }
    }

    func showTranscribing() {
        cancelHide()
        Task { @MainActor in self.state.phase = .transcribing }
        panel.orderFrontRegardless()
    }

    func showResult(_ text: String) {
        Task { @MainActor in self.state.phase = .done(text) }
        panel.orderFrontRegardless()
        scheduleHide()
    }

    func showError(_ msg: String) {
        Task { @MainActor in self.state.phase = .error(msg) }
        panel.orderFrontRegardless()
        scheduleHide()
    }

    // "hide" теперь = свернуть в покоящуюся точку, НЕ убирать с экрана.
    // Пилюля персистентна по требованию оператора — иначе непонятно, идёт запись или нет.
    func hide() {
        cancelHide()
        Task { @MainActor in self.state.phase = .idle }
        // Панель остаётся видимой; keepOnTop продолжает работать.
        panel.orderFrontRegardless()
    }

    // Полное скрытие — на случай если когда-нибудь понадобится (сейчас не используется).
    func hideCompletely() {
        cancelHide()
        stopKeepOnTop()
        Task { @MainActor in self.state.phase = .idle }
        panel.orderOut(nil)
    }

    private func scheduleHide() {
        cancelHide()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                if self.state.queueCount > 0 {
                    // ещё есть фоновые задачи — оставляем пилюлю висеть в transcribing
                    self.state.phase = .transcribing
                    self.panel.orderFrontRegardless()
                } else {
                    self.hide()
                }
            }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: work)
    }

    private func cancelHide() {
        hideWork?.cancel()
        hideWork = nil
    }

    func windowDidMove(_ notification: Notification) {
        let origin = panel.frame.origin
        UserDefaults.standard.set([Double(origin.x), Double(origin.y)], forKey: Self.positionPreferenceKey)
    }

    private func resize(to diameter: CGFloat) {
        let current = panel.frame
        guard current.width != diameter else { return }
        let resized = CGRect(x: current.midX - diameter / 2, y: current.midY - diameter / 2,
                             width: diameter, height: diameter)
        let frame = panel.screen.map { clamped(resized, to: $0.visibleFrame) } ?? resized
        panel.setFrame(frame, display: true)
    }

    private func clamped(_ frame: CGRect, to visible: CGRect) -> CGRect {
        let x = min(max(frame.minX, visible.minX), max(visible.minX, visible.maxX - frame.width))
        let y = min(max(frame.minY, visible.minY), max(visible.minY, visible.maxY - frame.height))
        return CGRect(origin: CGPoint(x: x, y: y), size: frame.size)
    }

    private func restorePosition() {
        if let coordinates = UserDefaults.standard.array(forKey: Self.positionPreferenceKey) as? [Double],
           coordinates.count == 2, coordinates.allSatisfy(\.isFinite) {
            let saved = CGRect(origin: CGPoint(x: coordinates[0], y: coordinates[1]), size: panel.frame.size)
            if let screen = NSScreen.screens.first(where: { $0.visibleFrame.intersects(saved) }) {
                panel.setFrameOrigin(clamped(saved, to: screen.visibleFrame).origin)
                return
            }
        }
        guard let screen = NSScreen.main else { return }
        let visible = screen.visibleFrame
        panel.setFrameOrigin(NSPoint(x: visible.midX - panel.frame.width / 2, y: visible.minY + 80))
    }
}

// MARK: - SwiftUI view

struct PillView: View {
    static let opacityPreferenceKey = "v2.indicator.opacity"
    static let opacityRange = 0.25...1.0

    private static let designDiameter: CGFloat = 108
    private var diameter: CGFloat { isFloating ? IndicatorPreferences.validDiameter(overlayDiameter) : 54 }
    @ObservedObject var state: PillState
    var isFloating = false
    var onDiameterChange: ((CGFloat) -> Void)? = nil
    @AppStorage(IndicatorPreferences.diameterKey) private var overlayDiameter = IndicatorPreferences.defaultDiameter
    @AppStorage(PillView.opacityPreferenceKey) private var overlayOpacity = 1.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Activity { case ready, recording, processing, done, error }

    private var activity: Activity {
        switch state.phase {
        case .idle: state.queueCount > 0 ? .processing : .ready
        case .recording: .recording
        case .transcribing: .processing
        case .done: .done
        case .error: .error
        }
    }

    var body: some View {
        ZStack {
            Circle().fill(rim.opacity(0.13))
            Circle()
                .fill(RadialGradient(colors: glass, center: UnitPoint(x: 0.34, y: 0.24),
                                     startRadius: 0, endRadius: 72))
                .overlay { Circle().strokeBorder(rim.opacity(0.46), lineWidth: 3) }
                .padding(5)
            Circle().strokeBorder(rim.opacity(0.23), lineWidth: 1)
                .padding(10)
            symbol
        }
        .foregroundStyle(PlanetTheme.ink)
        .frame(width: Self.designDiameter, height: Self.designDiameter)
        .clipShape(Circle())
        .scaleEffect(diameter / Self.designDiameter)
        .frame(width: diameter, height: diameter)
        .contentShape(Circle())
        .opacity(isFloating ? overlayOpacity : 1)
        .onChange(of: diameter) { _, diameter in onDiameterChange?(diameter) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(status)
        .help(status)
    }

    @ViewBuilder private var symbol: some View {
        switch activity {
        case .ready:
            Image(systemName: "mic").font(.system(size: 32, weight: .light))
        case .recording:
            if case .recording(let seconds) = state.phase {
                VStack(spacing: 5) {
                    Image(systemName: "mic").font(.system(size: 23, weight: .light))
                        .symbolEffect(.pulse, isActive: !reduceMotion)
                    Text("\(seconds) с")
                        .font(.system(size: 16, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                }
            }
        case .processing:
            ProgressView().controlSize(.large).tint(rim)
        case .done:
            Image(systemName: "checkmark").font(.system(size: 36, weight: .medium))
                .foregroundStyle(Color(red: 0.81, green: 0.98, blue: 0.91))
        case .error:
            Image(systemName: "exclamationmark").font(.system(size: 30, weight: .medium))
                .foregroundStyle(rim)
        }
    }

    private var glass: [Color] {
        switch activity {
        case .recording: [Color(red: 0.77, green: 0.58, blue: 0.98).opacity(0.93),
                          Color(red: 0.36, green: 0.18, blue: 0.59).opacity(0.89)]
        case .done: [Color(red: 0.24, green: 0.36, blue: 0.39).opacity(0.89),
                     Color(red: 0.13, green: 0.20, blue: 0.24).opacity(0.89)]
        case .processing: [Color(red: 0.40, green: 0.38, blue: 0.68).opacity(0.88),
                                     Color(red: 0.22, green: 0.17, blue: 0.34).opacity(0.88)]
        default: [Color(red: 0.25, green: 0.21, blue: 0.36).opacity(0.9),
                  Color(red: 0.14, green: 0.10, blue: 0.24).opacity(0.88)]
        }
    }

    private var rim: Color {
        switch activity {
        case .done: Color(red: 0.65, green: 0.82, blue: 0.77)
        case .error: Color(red: 0.98, green: 0.64, blue: 0.75)
        case .recording: Color(red: 0.84, green: 0.66, blue: 0.99)
        default: PlanetTheme.accent
        }
    }

    private var status: String {
        switch activity {
        case .ready: "Готов к диктовке"
        case .recording: "Идёт запись"
        case .processing: "Распознаём речь"
        case .done: "Диктовка готова"
        case .error:
            if case .error(let message) = state.phase { message } else { "Ошибка" }
        }
    }
}
