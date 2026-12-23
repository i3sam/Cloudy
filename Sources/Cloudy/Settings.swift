import AppKit
import SwiftUI
import CloudyCore

@MainActor
final class SettingsWindow {
    private var window: NSWindow?
    private var tabs: NSTabViewController?
    let state: AppState
    let controller: Controller

    init(state: AppState, controller: Controller) { self.state = state; self.controller = controller }

    static let pages: [(id: String, title: String, symbol: String, height: CGFloat)] = [
        ("general", "General", "gearshape", 440), ("brain", "Brain", "sparkles", 380), ("voice", "Voice", "waveform", 250),
        ("memory", "Memory", "brain.head.profile", 400), ("safety", "Safety", "hand.raised", 290),
        ("access", "Access", "lock.shield", 385), ("about", "About", "cloud", 300),
    ]

    var isOpen: Bool { window?.isVisible ?? false }

    func show(page: String? = nil) {
        NSApp.setActivationPolicy(.regular)
        if window == nil { build() }
        if let page, let i = Self.pages.firstIndex(where: { $0.id == page }) { tabs?.selectedTabViewItemIndex = i }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    private func build() {
        let tc = NSTabViewController()
        tc.tabStyle = .toolbar
        tc.transitionOptions = [.crossfade, .allowUserInteraction]
        for p in Self.pages {
            let host = NSHostingController(rootView: page(p.id).frame(width: 600, height: p.height))
            host.sizingOptions = [.preferredContentSize]
            host.title = p.title // the window takes its title from the page
            let item = NSTabViewItem(viewController: host)
            item.label = p.title
            item.image = NSImage(systemSymbolName: p.symbol, accessibilityDescription: p.title)
            tc.addTabViewItem(item)
        }
        let w = NSWindow(contentViewController: tc)
        w.styleMask = [.titled, .closable]
        w.toolbarStyle = .preference
        w.title = "Cloudy"
        w.isReleasedWhenClosed = false
        w.center()
        tabs = tc
        window = w
    }

    @ViewBuilder private func page(_ id: String) -> some View {
        Group {
            switch id {
            case "general": GeneralPage(state: state, controller: controller)
            case "brain": BrainPage(state: state, controller: controller)
            case "voice": VoicePage(state: state, controller: controller)
            case "memory": MemoryPage(memory: controller.memory, skills: controller.skills)
            case "safety": SafetyPage()
            case "access": AccessPage()
            default: AboutPage()
            }
        }
        .formStyle(.grouped)
        .font(.outfit(13.5))
    }
}

// MARK: - Pages

private struct SectionTitle: View {
    let text: String
    var body: some View { Text(text).font(.outfit(13, .semibold)).foregroundStyle(Theme.inkSoft) }
}

private struct GeneralPage: View {
    var state: AppState
    var controller: Controller
    @AppStorage("showInDock") private var showInDock = true
    @AppStorage("showCursor") private var showCursor = true
    @AppStorage("requireWake") private var requireWake = true
    @State private var launchAtLogin = LoginItem.enabled

    var body: some View {
        Form {
            Section {
                Toggle("Always listening", isOn: Binding(get: { state.listeningEnabled }, set: { controller.setListening($0) }))
                Toggle("Say “Cloudy” before longer tasks", isOn: $requireWake)
                Text("Instant commands like “new tab” or “scroll down” always work. Longer tasks start when you say “Cloudy” first, so conversations nearby never trigger anything.")
                    .font(.outfit(12)).foregroundStyle(Theme.muted)
            } header: { SectionTitle(text: "Listening") }
            Section {
                Toggle("Show in the Dock", isOn: $showInDock)
                    .onChange(of: showInDock) { NSApp.setActivationPolicy(showInDock ? .regular : .accessory) }
                Toggle("Show Cloudy on screen", isOn: $showCursor)
                    .onChange(of: showCursor) { state.cursorVisible = showCursor }
                Toggle("Open at login", isOn: $launchAtLogin).onChange(of: launchAtLogin) { LoginItem.set(launchAtLogin) }
                LabeledContent("Type a request") { KeyHint(text: "⌃ Space") }
                LabeledContent("Stop everything") { KeyHint(text: "Esc Esc") }
            } header: { SectionTitle(text: "Island") }
        }
    }
}

private struct BrainPage: View {
    var state: AppState
    var controller: Controller
    @AppStorage("provider") private var provider = Provider.chatgpt.rawValue
    @AppStorage("codexModel") private var codexModel = "gpt-6.1-terra"
    @AppStorage("codexFast") private var fast = true
    @State private var models: [String] = []
    @State private var key = ""
    @State private var modelName = ""
    @State private var busy = false

    var p: Provider { Provider(rawValue: provider) ?? .chatgpt }

    var body: some View {
        Form {
            Section {
                Picker("Brain", selection: $provider) {
                    ForEach(Provider.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .onChange(of: provider) { loadKey(); controller.codex.warmThread() }
            } header: { SectionTitle(text: "How it thinks") } footer: {
                Text("New tab, apps, volume and scrolling run on your Mac with no AI, in milliseconds.")
                    .font(.outfit(12)).foregroundStyle(Theme.muted)
            }
            if p == .chatgpt {
                Section {
                    HStack(spacing: 12) {
                        CloudBadge(mood: state.signedIn ? .happy : .idle, size: 30)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(state.signedIn ? state.accountLabel : "Not signed in").font(.outfit(14, .medium))
                            Text(state.signedIn ? "Connected · uses your ChatGPT plan" : state.brainStatus).font(.outfit(12)).foregroundStyle(Theme.muted)
                        }
                        Spacer()
                        if state.signedIn {
                            Button("Sign out") { Task { await controller.codex.signOut() } }.buttonStyle(TintButtonStyle())
                        } else {
                            Button(busy ? "Waiting…" : "Sign in with ChatGPT") {
                                busy = true
                                Task { _ = await controller.codex.signIn(); busy = false }
                            }
                            .buttonStyle(SkyButtonStyle(height: 34)).frame(width: 210).disabled(busy)
                        }
                    }
                    Picker("Model", selection: $codexModel) {
                        ForEach(models.isEmpty ? [codexModel] : models, id: \.self) { Text($0).tag($0) }
                    }
                    .onChange(of: codexModel) { controller.codex.warmThread() }
                    Toggle("Fast mode (uses more of your plan)", isOn: $fast)
                } header: { SectionTitle(text: "ChatGPT") }
                .task { models = await controller.codex.models() }
            } else {
                Section {
                    if p.needsKey {
                        SecureField("API key", text: $key).onSubmit { Keychain.set(p.rawValue, key) }
                            .onChange(of: key) { Keychain.set(p.rawValue, key) }
                    }
                    TextField("Model", text: $modelName, prompt: Text(p.defaultModel.isEmpty ? "Newest (automatic)" : p.defaultModel))
                        .onChange(of: modelName) { UserDefaults.standard.set(modelName, forKey: "model.\(p.rawValue)") }
                    Text(p == .ollama ? "Runs fully on this Mac with Ollama. Pick a model that can see images." : "Your key is stored in the macOS Keychain.")
                        .font(.outfit(12)).foregroundStyle(Theme.muted)
                } header: { SectionTitle(text: p.title) }
                .onAppear(perform: loadKey)
            }
        }
    }

    private func loadKey() {
        key = Keychain.get(p.rawValue) ?? ""
        modelName = UserDefaults.standard.string(forKey: "model.\(p.rawValue)") ?? ""
    }
}

private struct VoicePage: View {
    var state: AppState
    var controller: Controller
    var body: some View {
        Form {
            Section {
                LabeledContent("Microphone") {
                    HStack(spacing: 8) {
                        Waveform(level: state.micLevel)
                        Text(state.listeningEnabled ? "Listening" : "Off").foregroundStyle(Theme.muted)
                    }
                }
                LabeledContent("Recognition") { Text("On this Mac (private)").foregroundStyle(Theme.muted) }
                LabeledContent("Wake word") { Text("“Cloudy”").foregroundStyle(Theme.muted) }
            } header: { SectionTitle(text: "Voice") } footer: {
                Text("Audio never leaves your Mac. Only the words of a task are sent to the brain.")
                    .font(.outfit(12)).foregroundStyle(Theme.muted)
            }
        }
    }
}

private struct MemoryPage: View {
    let memory: MemoryStore
    let skills: SkillStore
    @State private var learned: [SkillStore.Skill] = []
    @State private var facts: [MemoryStore.Fact] = []
    @State private var newFact = ""
    var body: some View {
        Form {
            Section {
                if facts.isEmpty {
                    Text("Nothing yet. Say “Cloudy, remember my browser is Arc.”").foregroundStyle(Theme.muted)
                }
                ForEach(facts) { f in
                    HStack {
                        Text(f.text)
                        Spacer()
                        Button { memory.forget(f.id); reload() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.muted) }
                            .buttonStyle(.plain)
                    }
                }
                HStack {
                    TextField("Add a fact", text: $newFact).onSubmit(add)
                    Button("Add", action: add).buttonStyle(TintButtonStyle()).disabled(newFact.isEmpty)
                }
            } header: { SectionTitle(text: "What Cloudy remembers") }
            if !learned.isEmpty {
                Section {
                    ForEach(learned.prefix(40), id: \.request) { s in
                        HStack {
                            Text(s.request.prefix(1).uppercased() + s.request.dropFirst())
                            Text(s.place).foregroundStyle(Theme.muted)
                            Spacer()
                            Button { skills.forget(s); reload() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.muted) }
                                .buttonStyle(.plain)
                        }
                    }
                } header: { SectionTitle(text: "Learned to do instantly") }
            }
            Section {
                LabeledContent("Tasks done") { Text("\(memory.history.count)").foregroundStyle(Theme.muted) }
                Button("Forget everything", role: .destructive) { memory.forgetAll(); skills.forgetAll(); reload() }
            }
        }
        .onAppear(perform: reload)
    }
    private func add() { guard !newFact.isEmpty else { return }; memory.remember(newFact); newFact = ""; reload() }
    private func reload() { facts = memory.facts; learned = skills.all }
}

private struct SafetyPage: View {
    @AppStorage("confirmRisky") private var confirmRisky = true
    var body: some View {
        Form {
            Section {
                Toggle("Check with me first", isOn: $confirmRisky)
                Text("Before sending, posting, deleting, buying or typing into a password field, Cloudy asks in the Island. Say “yes” or “no”.")
                    .font(.outfit(12)).foregroundStyle(Theme.muted)
            } header: { SectionTitle(text: "Safety") }
            Section {
                LabeledContent("Stop anything") { KeyHint(text: "Esc Esc") }
                LabeledContent("Or say") { Text("“Stop”").foregroundStyle(Theme.muted) }
            }
        }
    }
}

private struct AccessPage: View {
    private let watcher = PermissionWatcher.shared
    var body: some View {
        Form {
            Section {
                ForEach(Permission.allCases) { p in PermissionRow(permission: p, granted: watcher.granted[p] ?? false) }
            } header: { SectionTitle(text: "Permissions") }
        }
    }
}

private struct AboutPage: View {
    var body: some View {
        VStack(spacing: 12) {
            FloatingBuddy(mood: .happy, scale: 1.6)
            Text("Cloudy").font(.outfit(26, .bold))
            Text("Version \(AppInfo.version) · Free and open source").font(.outfit(13)).foregroundStyle(Theme.muted)
            HStack(spacing: 10) {
                Button("GitHub") { NSWorkspace.shared.open(URL(string: "https://github.com/i3sam/Cloudy")!) }.buttonStyle(TintButtonStyle())
                Button("Open log") { NSWorkspace.shared.open(Log.url) }.buttonStyle(TintButtonStyle())
            }
        }
        .padding(30)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Login item

import ServiceManagement

enum LoginItem {
    static var enabled: Bool { SMAppService.mainApp.status == .enabled }
    static func set(_ on: Bool) {
        do { on ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() } catch { Log.write("login item: \(error)") }
    }
}
