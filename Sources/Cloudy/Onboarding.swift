import AppKit
import SwiftUI

@MainActor
final class OnboardingWindow {
    private var window: NSWindow?
    let state: AppState
    let controller: Controller

    init(state: AppState, controller: Controller) {
        self.state = state
        self.controller = controller
    }

    var isOpen: Bool { window?.isVisible ?? false }

    func bringToFront() {
        guard let window, window.isVisible else { return }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func show() {
        NSApp.setActivationPolicy(.regular)
        if let window { window.makeKeyAndOrderFront(nil); NSApp.activate(); return }
        let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 880, height: 660),
                         styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: OnboardingView(state: state, controller: controller, finish: { [weak self] in self?.close() }))
        w.center()
        window = w
        w.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func close() {
        UserDefaults.standard.set(true, forKey: "onboarded")
        window?.close()
        window = nil
    }
}

struct OnboardingView: View {
    var state: AppState
    var controller: Controller
    var finish: () -> Void
    var initialStep = 0
    @State private var step = 0
    @State private var signingIn = false
    @State private var showProviders = false
    private let watcher = PermissionWatcher.shared

    var body: some View {
        ZStack {
            Theme.wallpaper.ignoresSafeArea()
            // Soft clouds in the sky
            Ellipse().fill(.white.opacity(0.7)).frame(width: 420, height: 180).blur(radius: 40).offset(x: -300, y: 280)
            Ellipse().fill(.white.opacity(0.5)).frame(width: 360, height: 150).blur(radius: 44).offset(x: 320, y: -260)

            VStack(spacing: 16) {
                header
                Group {
                    switch step {
                    case 0: welcome
                    case 1: permissions
                    case 2: brain
                    default: ready
                    }
                }
                .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                        removal: .move(edge: .leading).combined(with: .opacity)))
            }
            .padding(EdgeInsets(top: 22, leading: 38, bottom: 30, trailing: 38))
            .frame(width: 540)
            .background(RoundedRectangle(cornerRadius: 34).fill(.white.opacity(0.62)))
            .glassEffect(.regular.tint(.white.opacity(0.2)), in: .rect(cornerRadius: 34))
            .overlay(RoundedRectangle(cornerRadius: 34).strokeBorder(.white.opacity(0.9), lineWidth: 1))
            .shadow(color: Color(hex: 0x191923, alpha: 0.16), radius: 35, y: 30)
            .animation(Theme.glide, value: step)
        }
        .font(.outfit(15))
        .foregroundStyle(Theme.ink)
        .frame(width: 880, height: 660)
        .onAppear {
            if initialStep > 0 { step = initialStep }
            else if !UserDefaults.standard.bool(forKey: "onboarded") {
                // Resume where you left off (e.g. after Screen Recording's "Quit & Reopen").
                step = min(3, UserDefaults.standard.integer(forKey: "onboardingStep"))
            }
            // Already set up, but a switch is off: go straight to it.
            else if !Permission.allGranted { step = 1 }
        }
        .onChange(of: step) { UserDefaults.standard.set(step, forKey: "onboardingStep") }
    }

    private var header: some View {
        HStack {
            Button { step = max(0, step - 1) } label: {
                Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold))
                    .frame(width: 32, height: 32).background(Circle().fill(Theme.ink.opacity(0.05)))
            }
            .buttonStyle(.plain)
            .opacity(step == 0 ? 0 : 1)
            Spacer()
            HStack(spacing: 6) {
                ForEach(0..<4, id: \.self) { i in
                    Capsule().fill(i == step ? Theme.sky500 : (i < step ? Theme.sky300 : Theme.ink.opacity(0.12)))
                        .frame(width: i == step ? 28 : 16, height: 5)
                }
            }
            Spacer()
            Color.clear.frame(width: 32, height: 32)
        }
    }

    private func title(_ t: String, _ sub: String) -> some View {
        VStack(spacing: 8) {
            Text(t).font(.outfit(30, .bold)).tracking(-0.6)
            Text(sub).font(.outfit(15)).foregroundStyle(Theme.inkSoft).multilineTextAlignment(.center).lineSpacing(3)
        }
    }

    // MARK: Steps

    private var welcome: some View {
        VStack(spacing: 18) {
            FloatingBuddy(mood: .happy)
            title("Meet Cloudy", "Say it, and your Mac does it.\nInstantly, by voice or text.")
            Button("Get started") { step = 1 }.buttonStyle(SkyButtonStyle(height: 56)).padding(.top, 8)
            privacyNote
        }
    }

    private var permissions: some View {
        VStack(spacing: 16) {
            FloatingBuddy(mood: .focus, scale: 1.4)
            title("Let Cloudy help", "Four quick switches. Cloudy asks only once.")
            VStack(spacing: 0) {
                ForEach(Permission.allCases) { p in
                    PermissionRow(permission: p, granted: watcher.granted[p] ?? false)
                    if p != Permission.allCases.last { Divider().padding(.leading, 58) }
                }
            }
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 20).fill(.white.opacity(0.7)))
            .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Theme.ink.opacity(0.06)))
            Button(Permission.allCases.allSatisfy { watcher.granted[$0] == true } ? "Continue" : "Continue anyway") { step = 2 }
                .buttonStyle(SkyButtonStyle(height: 52))
        }
    }

    private var brain: some View {
        VStack(spacing: 16) {
            FloatingBuddy(mood: state.signedIn ? .happy : .idle)
            title("Give Cloudy a brain", state.signedIn ? "Connected to \(state.accountLabel).\nInstant commands never need it." : "Sign in with ChatGPT to use your plan.\nNo API key, nothing to install.")
            if state.signedIn {
                Button("Continue") { step = 3 }.buttonStyle(SkyButtonStyle(height: 56)).padding(.top, 8)
            } else {
                Button {
                    signingIn = true
                    Task {
                        let ok = await controller.codex.signIn()
                        signingIn = false
                        NSApp.activate()
                        if ok { step = 3 }
                    }
                } label: {
                    HStack(spacing: 10) {
                        if signingIn { ProgressView().controlSize(.small).tint(.white) }
                        Text(signingIn ? "Waiting for your browser…" : "Sign in with ChatGPT")
                    }
                }
                .buttonStyle(SkyButtonStyle(height: 56)).padding(.top, 8)
                .disabled(signingIn)
            }
            HStack(spacing: 10) {
                Button { openSettings(); } label: { Label("Use an API key", systemImage: "key") }.buttonStyle(SoftButtonStyle(height: 48))
                Button {
                    UserDefaults.standard.set(Provider.ollama.rawValue, forKey: "provider")
                    // Only "all set" if it really is. Otherwise show what's missing.
                    Task { await LocalAI.shared.refresh(); if case .ready = LocalAI.shared.status { step = 3 } else { openSettings() } }
                } label: { Label("Run on this Mac", systemImage: "desktopcomputer") }.buttonStyle(SoftButtonStyle(height: 48))
            }
            if !state.signedIn, !state.brainStatus.isEmpty, state.brainStatus != "Not signed in" {
                Text(state.brainStatus).font(.outfit(12)).foregroundStyle(Theme.muted)
            }
            privacyNote
        }
    }

    private var ready: some View {
        VStack(spacing: 18) {
            FloatingBuddy(mood: .happy)
            if canHear { title("You're all set", "Cloudy is listening. Just talk.") }
            else { title("Cloudy can't hear you yet", "Allow Microphone and Speech Recognition first.") }
            VStack(spacing: 10) {
                Example(text: "Open a new tab", note: "instant")
                Example(text: "Scroll down", note: "instant")
                Example(text: "Find flights to Tokyo next Friday", note: "AI")
            }
            HStack(spacing: 14) {
                Tip(keys: "⌃ Space", text: "type instead")
                Tip(keys: "Esc Esc", text: "stop anything")
            }
            Button(canHear ? "Done" : "Show me the switches") { if canHear { finish() } else { step = 1 } }.buttonStyle(SkyButtonStyle(height: 52))
        }
    }

    private var canHear: Bool { watcher.granted[.microphone] == true && watcher.granted[.speech] == true }

    private var privacyNote: some View {
        HStack(spacing: 6) {
            Image(systemName: "lock.fill").font(.system(size: 10))
            Text("Your voice stays on your Mac. Screenshots go only to the brain you pick.")
        }
        .font(.outfit(12)).foregroundStyle(Theme.muted).padding(.top, 2)
    }

    private func openSettings() {
        NotificationCenter.default.post(name: .openSettings, object: "brain")
    }
}

extension Notification.Name {
    static let openSettings = Notification.Name("cloudy.openSettings")
}

struct FloatingBuddy: View {
    var mood: AppState.Mood
    var scale: CGFloat = 2
    @State private var up = false
    var body: some View {
        // Cloudy on its own: no arrow, same as on screen.
        CloudBadge(mood: mood, size: 50 * scale)
            .frame(width: PointerBuddy.baseSize.width * scale, height: PointerBuddy.baseSize.height * scale)
            .offset(y: up ? -4 : 0)
            .onAppear { withAnimation(.easeInOut(duration: 1.5).repeatForever()) { up = true } }
    }
}

struct PermissionRow: View {
    let permission: Permission
    let granted: Bool
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: permission.symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.sky500)
                .frame(width: 32, height: 32)
                .background(Circle().fill(Theme.sky100))
            VStack(alignment: .leading, spacing: 1) {
                Text(permission.title).font(.outfit(15, .medium))
                Text(permission.detail).font(.outfit(12.5)).foregroundStyle(Theme.muted)
            }
            Spacer()
            if granted {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 20)).foregroundStyle(Theme.success)
                    .transition(.scale.combined(with: .opacity))
            } else {
                Button("Allow") { permission.request() }.buttonStyle(TintButtonStyle())
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .animation(Theme.spring, value: granted)
    }
}

private struct Example: View {
    let text: String, note: String
    var body: some View {
        HStack {
            Image(systemName: "waveform").foregroundStyle(Theme.sky500)
            Text("“\(text)”").font(.outfit(15, .medium))
            Spacer()
            Text(note).font(.outfit(12, .medium)).foregroundStyle(note == "instant" ? Theme.skyText : Theme.muted)
                .padding(.horizontal, 8).frame(height: 22)
                .background(Capsule().fill(note == "instant" ? Theme.sky100 : Theme.ink.opacity(0.05)))
        }
        .padding(.horizontal, 16).frame(height: 44)
        .background(RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.75)))
    }
}

private struct Tip: View {
    let keys: String, text: String
    var body: some View {
        HStack(spacing: 6) {
            KeyHint(text: keys)
            Text(text).font(.outfit(13)).foregroundStyle(Theme.muted)
        }
    }
}
