import AppKit
import AVFoundation
import Speech
import SwiftUI

enum Permission: String, CaseIterable, Identifiable {
    case accessibility, screen, microphone, speech
    var id: String { rawValue }

    var title: String {
        switch self {
        case .accessibility: return "Accessibility"
        case .screen: return "Screen Recording"
        case .microphone: return "Microphone"
        case .speech: return "Speech Recognition"
        }
    }
    var detail: String {
        switch self {
        case .accessibility: return "Click, type and scroll for you"
        case .screen: return "See your whole screen, in every app"
        case .microphone: return "Hear “open a new tab”"
        case .speech: return "Understand you, on this Mac"
        }
    }
    var symbol: String {
        switch self {
        case .accessibility: return "cursorarrow.click.2"
        case .screen: return "rectangle.dashed.badge.record"
        case .microphone: return "mic.fill"
        case .speech: return "waveform"
        }
    }
    var granted: Bool {
        switch self {
        case .accessibility: return AX.trusted
        case .screen: return CGPreflightScreenCaptureAccess()
        case .microphone: return AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        case .speech: return SFSpeechRecognizer.authorizationStatus() == .authorized
        }
    }
    var settingsURL: URL {
        let pane: String
        switch self {
        case .accessibility: pane = "Privacy_Accessibility"
        case .screen: pane = "Privacy_ScreenCapture"
        case .microphone: pane = "Privacy_Microphone"
        case .speech: pane = "Privacy_SpeechRecognition"
        }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!
    }
    var needsDrag: Bool { self == .accessibility || self == .screen }

    @MainActor
    func request() {
        switch self {
        case .accessibility:
            AX.promptTrust()
            NSWorkspace.shared.open(settingsURL)
            DragHelper.shared.show(for: self)
        case .screen:
            if !CGRequestScreenCaptureAccess() {
                NSWorkspace.shared.open(settingsURL)
                DragHelper.shared.show(for: self)
            }
        case .microphone:
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .notDetermined: AVCaptureDevice.requestAccess(for: .audio) { _ in }
            default: NSWorkspace.shared.open(settingsURL)
            }
        case .speech:
            switch SFSpeechRecognizer.authorizationStatus() {
            case .notDetermined: SFSpeechRecognizer.requestAuthorization { _ in }
            default: NSWorkspace.shared.open(settingsURL)
            }
        }
    }

    static var allGranted: Bool { allCases.allSatisfy(\.granted) }
}

/// Watches permission changes so the UI updates by itself.
@MainActor
@Observable
final class PermissionWatcher {
    static let shared = PermissionWatcher()
    var granted: [Permission: Bool] = [:]
    private var timer: Timer?
    var onChange: (() -> Void)?

    init() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in Task { @MainActor in self?.refresh() } }
    }

    func refresh() {
        var now: [Permission: Bool] = [:]
        for p in Permission.allCases { now[p] = p.granted }
        if now != granted {
            let before = granted
            granted = now
            Log.write("permissions: " + Permission.allCases.map { "\($0.rawValue) \(now[$0] == true ? "on" : "OFF")" }.joined(separator: ", "))
            if !before.isEmpty { onChange?() }
            for p in Permission.allCases where now[p] == true && before[p] == false { DragHelper.shared.hide(p) }
        }
    }
}

// MARK: - "Drag Cloudy to the list above" helper

@MainActor
final class DragHelper {
    static let shared = DragHelper()
    private var panel: FloatingPanel?
    private var current: Permission?

    func show(for p: Permission) {
        hide(nil)
        current = p
        let size = CGSize(width: 440, height: 110)
        let panel = FloatingPanel(size: size)
        panel.level = .floating
        let host = NSHostingView(rootView: DragHelperView(permission: p, onClose: { [weak self] in self?.hide(nil) }))
        host.frame = CGRect(origin: .zero, size: size)
        panel.contentView = host
        self.panel = panel
        position(size)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.25; panel.animator().alphaValue = 1 }
        // System Settings takes a moment to open; follow its window.
        for delay in [0.4, 0.9, 1.6] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.position(size) }
        }
    }

    func hide(_ p: Permission?) {
        guard p == nil || p == current, let panel else { return }
        self.panel = nil
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.2; panel.animator().alphaValue = 0 }) { panel.orderOut(nil) }
    }

    /// Centres the helper just below the System Settings window.
    private func position(_ size: CGSize) {
        guard let panel else { return }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 900
        var anchor: CGRect?
        if let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] {
            for w in list where (w[kCGWindowOwnerName as String] as? String) == "System Settings" && (w[kCGWindowLayer as String] as? Int) == 0 {
                if let b = w[kCGWindowBounds as String] as? [String: CGFloat], let x = b["X"], let y = b["Y"], let wd = b["Width"], let h = b["Height"] {
                    anchor = CGRect(x: x, y: primaryHeight - y - h, width: wd, height: h)  // to AppKit coordinates
                    break
                }
            }
        }
        let screen = NSScreen.main?.visibleFrame ?? .zero
        var origin: CGPoint
        if let a = anchor {
            origin = CGPoint(x: a.midX - size.width / 2, y: a.minY - size.height - 10)
            if origin.y < screen.minY { origin.y = a.minY + 16 }
        } else {
            origin = CGPoint(x: screen.midX - size.width / 2, y: screen.minY + 40)
        }
        panel.setFrameOrigin(origin)
    }
}

private struct DragHelperView: View {
    let permission: Permission
    var onClose: () -> Void
    @State private var nudge = false

    var body: some View {
        HStack(spacing: 14) {
            DraggableAppIcon()
                .frame(width: 52, height: 52)
                .offset(y: nudge ? -5 : 0)
                .help("Drag me into the list")
            VStack(alignment: .leading, spacing: 3) {
                Text("Drag Cloudy to the list above")
                    .font(.outfit(15, .semibold)).foregroundStyle(Theme.ink)
                Text("to allow \(permission.title), then switch it on.")
                    .font(.outfit(13)).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 0)
            Image(systemName: "arrow.up")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(Theme.sky500)
                .offset(y: nudge ? -4 : 2)
            Button(action: onClose) {
                Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.muted)
                    .frame(width: 22, height: 22).background(Circle().fill(Theme.ink.opacity(0.06)))
            }.buttonStyle(.plain)
        }
        .padding(.horizontal, 18)
        .frame(width: 420, height: 84)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.sky200, lineWidth: 1))
        .shadow(color: .black.opacity(0.28), radius: 22, y: 10)
        .environment(\.colorScheme, .light)
        .frame(width: 440, height: 110)
        .onAppear { withAnimation(.easeInOut(duration: 0.9).repeatForever()) { nudge = true } }
    }
}

/// The app icon as a real Finder-style file drag (public.file-url), which System Settings' lists accept.
struct DraggableAppIcon: NSViewRepresentable {
    func makeNSView(context: Context) -> DragIconView { DragIconView() }
    func updateNSView(_ v: DragIconView, context: Context) {}
}

final class DragIconView: NSView, NSDraggingSource {
    private let icon = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)

    override func draw(_ dirtyRect: NSRect) { icon.draw(in: bounds) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    override func mouseDown(with event: NSEvent) {
        let url = Bundle.main.bundleURL as NSURL
        let item = NSDraggingItem(pasteboardWriter: url)
        item.setDraggingFrame(bounds, contents: icon)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        [.copy, .link, .generic]
    }
}
