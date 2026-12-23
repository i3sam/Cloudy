import AppKit
import SwiftUI

/// A borderless panel that never steals focus (except while typing).
final class FloatingPanel: NSPanel {
    var allowKey = false
    override var canBecomeKey: Bool { allowKey }
    override var canBecomeMain: Bool { false }

    init(size: CGSize, clickThrough: Bool = false) {
        super.init(contentRect: CGRect(origin: .zero, size: size),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isMovable = false
        hidesOnDeactivate = false
        ignoresMouseEvents = clickThrough
        isReleasedWhenClosed = false
        animationBehavior = .none
        appearance = NSAppearance(named: .aqua)
    }
}

@MainActor
final class IslandController {
    static let size = CGSize(width: 640, height: 132)
    let panel = FloatingPanel(size: IslandController.size)
    let state: AppState
    let controller: Controller
    var pillFrame: CGRect = .zero   // in the panel's SwiftUI (top-left) coordinates
    private var mouseTimer: Timer?

    init(state: AppState, controller: Controller) {
        self.state = state
        self.controller = controller
        let view = IslandView(state: state,
                              onSubmit: { [weak self] text in self?.submit(text) },
                              onStop: { controller.stopEverything() },
                              onToggleListen: { [weak state] in controller.setListening(!(state?.listeningEnabled ?? true)) },
                              onTap: { [weak self] in self?.beginTyping() },
                              onCancelTyping: { [weak self] in self?.endTyping() },
                              onPillFrame: { [weak self] r in
                                  self?.pillFrame = r
                              })
        let host = FirstClickHostingView(rootView: view)
        host.frame = CGRect(origin: .zero, size: Self.size)
        panel.contentView = host
        place()
        panel.ignoresMouseEvents = true
        panel.acceptsMouseMovedEvents = true
        panel.orderFrontRegardless()
        // Only the pill takes clicks; everything around it passes through to the app below.
        mouseTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.updateMouse() }
        }
        // React on every mouse move too, so the pill is clickable the instant you reach it.
        let move: (NSEvent) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.updateMouse() } }
        NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: move)
        NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { move($0); return $0 }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.place() }
        }
    }

    /// Top centre of the screen with the mouse, just under the menu bar.
    func place() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens[0]
        let top = screen.visibleFrame.maxY - 6
        panel.setFrameOrigin(CGPoint(x: screen.frame.midX - Self.size.width / 2, y: top - Self.size.height))
    }

    private func updateMouse() {
        if state.phase == .typing || state.phase == .confirm || state.phase == .working {
            if state.phase == .typing { panel.ignoresMouseEvents = false; return }
        }
        let m = NSEvent.mouseLocation
        let f = panel.frame
        let local = CGPoint(x: m.x - f.minX, y: f.height - (m.y - f.minY))
        let inside = pillFrame.insetBy(dx: -14, dy: -10).contains(local)
        if panel.ignoresMouseEvents == inside { panel.ignoresMouseEvents = !inside }
    }

    func toggleTyping() {
        state.phase == .typing ? endTyping() : beginTyping()
    }

    func beginTyping() {
        guard state.phase != .working && state.phase != .confirm else { return }
        place()
        state.typed = ""
        state.phase = .typing
        panel.allowKey = true
        panel.makeKeyAndOrderFront(nil)
    }

    func endTyping() {
        panel.allowKey = false
        panel.resignKey()
        if state.phase == .typing { state.phase = state.listeningEnabled ? .idle : .muted }
    }

    private func submit(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        endTyping()
        guard !t.isEmpty else { return }
        controller.handle(t, typed: true)
    }
}

// MARK: - View

struct IslandView: View {
    @Bindable var state: AppState
    var onSubmit: (String) -> Void
    var onStop: () -> Void
    var onToggleListen: () -> Void = {}
    var onTap: () -> Void
    var onCancelTyping: () -> Void
    var onPillFrame: (CGRect) -> Void = { _ in }
    @FocusState private var fieldFocused: Bool
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 0) {
            pill
            if state.phase == .confirm {
                // Hands-free: tell people they can just answer out loud.
                HStack(spacing: 6) {
                    Image(systemName: "mic.fill").font(.system(size: 10, weight: .semibold))
                    Text("Say “Allow” or “Cancel”")
                }
                .font(.outfit(12, .medium))
                .foregroundStyle(Theme.ink.opacity(0.75))
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(Capsule().fill(Color.white.opacity(0.92)))
                .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
                .padding(.top, 6)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
            Spacer(minLength: 0)
        }
        .frame(width: IslandController.size.width, height: IslandController.size.height, alignment: .top)
        .padding(.top, 4)
        .animation(Theme.spring, value: state.phase)
        .animation(Theme.spring, value: state.step)
        .animation(Theme.spring, value: hovering)
        .environment(\.colorScheme, .light)
    }

    private var pill: some View {
        content
            .font(.outfit(14, .medium))
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, horizontalPadding)
            .frame(height: 38)
            // Frosted, but always bright: readable over dark apps, dark mode and busy wallpapers.
            .background {
                ZStack {
                    Capsule().fill(.ultraThinMaterial)
                    Capsule().fill(LinearGradient(colors: [Color.white.opacity(0.95), Theme.sky50.opacity(0.92)],
                                                  startPoint: .top, endPoint: .bottom))
                }
            }
            .overlay(Capsule().strokeBorder(Theme.ink.opacity(0.08), lineWidth: 0.75))
            .overlay(Capsule().inset(by: 0.75).strokeBorder(Color.white, lineWidth: 0.75).blendMode(.plusLighter))
            .shadow(color: .black.opacity(0.22), radius: 12, y: 5)
            .shadow(color: Theme.sky700.opacity(0.12), radius: 2, y: 1)
            .contentShape(Capsule())
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { r in onPillFrame(r) }
            .onHover { hovering = $0 }
            .onTapGesture { if state.phase == .idle || state.phase == .muted || state.phase == .done || state.phase == .problem { onTap() } }
            .fixedSize()
    }

    private var horizontalPadding: CGFloat {
        switch state.phase {
        case .idle, .muted: return 10
        default: return 12
        }
    }

    @ViewBuilder private var content: some View {
        switch state.phase {
        case .idle:
            HStack(spacing: 8) {
                CloudBadge(mood: .idle, size: 22)
                Text("Listening").foregroundStyle(Theme.muted)
                Waveform(level: state.micLevel)
                listenButton
            }
        case .muted:
            HStack(spacing: 8) {
                CloudBadge(mood: .idle, size: 22).opacity(0.7)
                Image(systemName: "mic.slash.fill").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
                Text("Paused").foregroundStyle(Theme.muted)
                listenButton
            }
        case .hearing:
            HStack(spacing: 9) {
                CloudBadge(mood: .listen, size: 22)
                Text("Listening…").foregroundStyle(Theme.muted)
                Waveform(level: state.micLevel)
                listenButton
            }
        case .typing:
            HStack(spacing: 9) {
                CloudBadge(mood: .listen, size: 22)
                TextField("Ask Cloudy…", text: $state.typed)
                    .textFieldStyle(.plain)
                    .font(.outfit(14.5, .regular))
                    .frame(width: 340)
                    .focused($fieldFocused)
                    .onSubmit { onSubmit(state.typed) }
                    .onExitCommand { onCancelTyping() }
                    .onAppear { DispatchQueue.main.async { fieldFocused = true } }
                KeyHint(text: "↩")
            }
        case .working:
            HStack(spacing: 9) {
                Orb()
                if !workingText.isEmpty {
                    Text(workingText)
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                        .frame(maxWidth: 260, alignment: .leading)
                        .contentTransition(.opacity)
                        .id(workingText)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
                // Only show a timer for long tasks.
                if let start = state.taskStart {
                    TimelineView(.periodic(from: start, by: 1)) { ctx in
                        if ctx.date.timeIntervalSince(start) >= 6 {
                            Text(Self.elapsed(from: start, to: ctx.date))
                                .font(.outfit(13, .medium)).monospacedDigit()
                                .foregroundStyle(Theme.muted)
                        }
                    }
                }
                Button(action: onStop) {
                    ZStack {
                        Circle().fill(Theme.ink.opacity(0.08))
                        RoundedRectangle(cornerRadius: 2).fill(Theme.ink.opacity(0.75)).frame(width: 8, height: 8)
                    }
                    .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .help("Stop (Esc Esc)")
            }
        case .confirm:
            HStack(spacing: 9) {
                CloudBadge(mood: .wide, size: 22)
                Text(state.confirmQuestion).lineLimit(1).frame(maxWidth: 300, alignment: .leading)
                Button("Cancel") { state.confirmHandler?(false) }.buttonStyle(PillButton(primary: false))
                Button("Allow") { state.confirmHandler?(true) }.buttonStyle(PillButton(primary: true))
            }
        case .done:
            HStack(spacing: 8) {
                ZStack {
                    Circle().fill(Theme.success)
                    Image(systemName: "checkmark").font(.system(size: 10, weight: .heavy)).foregroundStyle(.white)
                }
                .frame(width: 20, height: 20)
                .transition(.scale)
                Text(state.result).lineLimit(1).frame(maxWidth: 420, alignment: .leading)
            }
        case .problem:
            HStack(spacing: 8) {
                CloudBadge(mood: .worried, size: 22)
                Text(state.result).lineLimit(2).frame(maxWidth: 440, alignment: .leading)
                    .foregroundStyle(Theme.inkSoft)
            }
        }
    }

    /// Only what it's doing ("Clicking “Inbox”"). Never an echo of what you said.
    private var workingText: String {
        ["Thinking", "Looking"].contains { state.step.hasPrefix($0) } ? "" : state.step
    }

    /// Pause / resume listening, right on the bar.
    private var listenButton: some View {
        Button(action: onToggleListen) {
            Image(systemName: state.listeningEnabled ? "pause.fill" : "play.fill")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(Theme.ink.opacity(0.7))
                .frame(width: 22, height: 22)
                .background(Circle().fill(Theme.ink.opacity(0.07)))
        }
        .buttonStyle(.plain)
        .help(state.listeningEnabled ? "Pause listening" : "Listen again")
    }

    static func elapsed(from a: Date, to b: Date) -> String {
        let s = max(0, Int(b.timeIntervalSince(a)))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// Five soft bars that follow your voice.
struct Waveform: View {
    var level: Double
    private let weights: [Double] = [0.45, 0.8, 1, 0.75, 0.5]
    var body: some View {
        HStack(spacing: 2.5) {
            ForEach(0..<5, id: \.self) { i in
                Capsule()
                    .fill(LinearGradient(colors: [Theme.sky400, Theme.sky500], startPoint: .top, endPoint: .bottom))
                    .frame(width: 3, height: 4 + 12 * min(1, level * 1.6) * weights[i])
            }
        }
        .frame(height: 16)
        .animation(.easeOut(duration: 0.12), value: level)
    }
}

/// The "Working" orb: a soft sky ring that turns.
struct Orb: View {
    @State private var spin = false
    var body: some View {
        ZStack {
            Circle().fill(Theme.sky100)
            Circle()
                .trim(from: 0.08, to: 0.78)
                .stroke(AngularGradient(colors: [Theme.sky200, Theme.sky500], center: .center), style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
                .rotationEffect(.degrees(spin ? 360 : 0))
            Circle().fill(Theme.sky500).frame(width: 6, height: 6)
        }
        .frame(width: 20, height: 20)
        .onAppear { withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) { spin = true } }
    }
}

struct KeyHint: View {
    var text: String
    var body: some View {
        Text(text).font(.outfit(11, .semibold)).foregroundStyle(Theme.muted)
            .padding(.horizontal, 6).frame(height: 18)
            .background(RoundedRectangle(cornerRadius: 5).fill(Theme.ink.opacity(0.06)))
    }
}

struct PillButton: ButtonStyle {
    var primary: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.outfit(13, .semibold))
            .foregroundStyle(primary ? .white : Theme.ink)
            .padding(.horizontal, 12).frame(height: 26)
            .background {
                if primary { Capsule().fill(Theme.skyButton) } else { Capsule().fill(Theme.ink.opacity(0.07)) }
            }
            .opacity(configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
    }
}

private struct PillFrameKey: PreferenceKey {
    static let defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) { value = nextValue() }
}

/// Buttons on a floating bar must work on the very first click, even while another app is active.
final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
