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

    /// Every page is the same size, so the window never jumps.
    static let size = CGSize(width: 600, height: 600)
    static let pages: [(id: String, title: String, symbol: String)] = [
        ("home", "Home", "cloud"), ("brain", "AI", "sparkles"), ("memory", "Memory", "brain.head.profile"),
        ("options", "Options", "gearshape"), ("access", "Access", "lock.shield"),
    ]

    var isOpen: Bool { window?.isVisible ?? false }

    func show(page: String? = nil) {
        NSApp.setActivationPolicy(.regular)
        if window == nil { build() }
        if let page, let i = Self.pages.firstIndex(where: { $0.id == page }) { tabs?.selectedTabViewItemIndex = i }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    /// For checking the look: opens behind everything else, without taking over.
    func showQuietly(page: String) -> NSWindow? {
        if window == nil { build() }
        if let i = Self.pages.firstIndex(where: { $0.id == page }) { tabs?.selectedTabViewItemIndex = i }
        window?.orderBack(nil)
        return window
    }

    private func build() {
        let tc = NSTabViewController()
        tc.tabStyle = .toolbar
        tc.transitionOptions = [.crossfade, .allowUserInteraction]
        for p in Self.pages {
            let host = NSHostingController(rootView: page(p.id).frame(width: Self.size.width, height: Self.size.height))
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
            case "home": HomePage(state: state, controller: controller, go: { [weak self] in self?.show(page: $0) })
            case "brain": BrainPage(state: state, controller: controller)
            case "memory": MemoryPage(memory: controller.memory, skills: controller.skills)
            case "options": OptionsPage(state: state, controller: controller)
            default: AccessPage()
            }
        }
        .formStyle(.grouped)
        .font(.outfit(13.5))
    }
}

// MARK: - Pages

/// Title and one line under it: the same place, size and margins on every page.
private struct PageTitle: View {
    static let margin: CGFloat = 24
    let title: String, line: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.outfit(24, .bold)).tracking(-0.5).foregroundStyle(Theme.ink)
            Text(line).font(.outfit(14)).foregroundStyle(Theme.inkSoft)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A page of settings under its title.
private struct FormPage<C: View>: View {
    let title: String, line: String
    @ViewBuilder var content: C
    var body: some View {
        VStack(spacing: 0) {
            PageTitle(title: title, line: line).padding(.horizontal, PageTitle.margin).padding(.top, PageTitle.margin)
            Form { content }.contentMargins(.horizontal, PageTitle.margin - 20, for: .scrollContent).contentMargins(.top, 0, for: .scrollContent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.white)
        .scrollContentBackground(.hidden)
    }
}

private struct SectionTitle: View {
    let text: String
    var body: some View { Text(text).font(.outfit(13, .semibold)).foregroundStyle(Theme.inkSoft) }
}

/// The first thing you see: is it on, what can I say, is everything in order.
private struct HomePage: View {
    var state: AppState
    var controller: Controller
    var go: (String) -> Void
    @AppStorage("provider") private var provider = Provider.chatgpt.rawValue
    private let watcher = PermissionWatcher.shared
    private let updater = Updater.shared

    private var off: Int { Permission.allCases.filter { watcher.granted[$0] != true }.count }
    private var canHear: Bool { watcher.granted[.microphone] == true && watcher.granted[.speech] == true }
    private var on: Bool { state.listeningEnabled && canHear }

    var body: some View {
        VStack(spacing: 0) {
            FloatingBuddy(mood: on ? .happy : .idle, scale: 1.7).padding(.top, 6)
            Text(!canHear ? "Cloudy can’t hear you yet" : on ? "Cloudy is listening" : "Cloudy is paused")
                .font(.outfit(28, .bold)).tracking(-0.6).foregroundStyle(Theme.ink)
            Text(!canHear ? "Turn on the microphone and it’s ready." : on ? "Just say what you want. No button to hold." : "It hears nothing until you start it again.")
                .font(.outfit(15)).foregroundStyle(Theme.inkSoft).padding(.top, 4)
            Button(!canHear ? "Turn it on" : on ? "Pause" : "Start listening") {
                if !canHear { go("access") } else { controller.setListening(!state.listeningEnabled) }
            }
            .buttonStyle(HomeButtonStyle(strong: !on)).padding(.top, 16)

            VStack(alignment: .leading, spacing: 10) {
                Text("Try saying").font(.outfit(13, .semibold)).foregroundStyle(Theme.inkSoft)
                HStack(spacing: 8) { ForEach(["Open a new tab", "Scroll down", "Summarize this page"], id: \.self) { t in
                    Text("“\(t)”").font(.outfit(14.5, .medium)).foregroundStyle(Theme.ink).lineLimit(1).fixedSize()
                        .padding(.horizontal, 15).frame(height: 38).background(Capsule().fill(.white)).shadow(color: Theme.skyText.opacity(0.1), radius: 7, y: 3)
                } }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 26)

            HStack(spacing: 10) {
                let brain = brainLine
                StatusTile(symbol: "sparkles", title: "AI", line: brain.text, good: brain.good) { go("brain") }
                StatusTile(symbol: "lock.shield", title: "Access", line: off == 0 ? "All on" : "\(off) switched off", good: off == 0) { go("access") }
                let u = updateLine
                StatusTile(symbol: "arrow.down.circle", title: "Version \(AppInfo.version)", line: u.text, good: u.good, action: u.action)
            }
            .padding(.top, 20)

            if !updater.whatsNew.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text("New in \(AppInfo.version)").font(.outfit(13, .semibold)).foregroundStyle(Theme.inkSoft)
                    ForEach(updater.whatsNew.prefix(3), id: \.self) { Text($0).font(.outfit(14)).foregroundStyle(Theme.ink) }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 16)
            }
            Spacer(minLength: 0)
            HStack(spacing: 18) {
                HStack(spacing: 6) { KeyHint(text: "⌃ Space"); Text("type instead") }
                HStack(spacing: 6) { KeyHint(text: "Esc Esc"); Text("stop anything") }
            }
            .font(.outfit(13)).foregroundStyle(Theme.muted)
        }
        .padding(PageTitle.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(PageSky())
    }

    private var brainLine: (text: String, good: Bool) {
        switch Provider(rawValue: provider) ?? .chatgpt {
        case .chatgpt: return state.signedIn ? ("ChatGPT, ready", true) : ("Sign in", false)
        case .ollama:
            switch LocalAI.shared.status {
            case .ready(let m): return ((LocalModel.named(m)?.name ?? m), true)
            case .downloading(let p): return ("Downloading \(Int(p * 100))%", true)
            case .checking: return ("On this Mac", true)
            default: return ("Finish setting up", false)
            }
        case let p: return (Keychain.get(p.rawValue) ?? "").isEmpty ? ("Add your key", false) : (p.short, true)
        }
    }

    private var updateLine: (text: String, good: Bool, action: () -> Void) {
        let check = { _ = Task { await updater.check(asked: true) } }
        switch updater.status {
        case .checking: return ("Checking…", true, {})
        case .downloading(let v, let p): return ("Getting \(v), \(Int(p * 100))%", true, {})
        case .ready(let v): return ("Restart for \(v)", false, { updater.install() })
        case .installing: return ("Restarting…", true, {})
        case .failed: return ("See Options", false, { go("options") })
        case .upToDate: return ("Up to date", true, check)
        case .idle: return ("Updates itself", true, check)
        }
    }
}

private struct StatusTile: View {
    let symbol: String, title: String, line: String, good: Bool
    var action: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.sky500)
                    Spacer()
                    Image(systemName: good ? "checkmark.circle.fill" : "arrow.right.circle.fill").font(.system(size: 14)).foregroundStyle(good ? Theme.success : Theme.sky500)
                }
                .frame(height: 18).padding(.bottom, 5)
                Text(title).font(.outfit(12.5)).foregroundStyle(Theme.muted)
                Text(line).font(.outfit(14.5, .semibold)).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.8)
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.white))
            .shadow(color: Theme.skyText.opacity(over ? 0.2 : 0.1), radius: over ? 12 : 8, y: 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { over = $0 }.animation(.easeOut(duration: 0.15), value: over)
    }
}

private struct HomeButtonStyle: ButtonStyle {
    var strong: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.outfit(16, .semibold)).foregroundStyle(strong ? .white : Theme.skyText)
            .padding(.horizontal, 26).frame(height: 44)
            .background(Capsule().fill(strong ? AnyShapeStyle(Theme.skyButton) : AnyShapeStyle(.white)))
            .shadow(color: Theme.skyText.opacity(0.18), radius: 9, y: 4)
            .scaleEffect(configuration.isPressed ? 0.97 : 1).animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// The same soft sky as the website and the welcome screens.
private struct PageSky: View {
    var body: some View {
        LinearGradient(colors: [Theme.sky200, Theme.sky50, .white], startPoint: .top, endPoint: .bottom)
            .overlay(alignment: .topTrailing) { puff(460, 230).offset(x: 130, y: -10) }
            .overlay(alignment: .topLeading) { puff(420, 210).offset(x: -150, y: 90) }
            .clipped()
    }
    private func puff(_ w: CGFloat, _ h: CGFloat) -> some View {
        EllipticalGradient(colors: [.white.opacity(0.9), .white.opacity(0.45), .white.opacity(0)], center: .center).frame(width: w, height: h)
    }
}

private struct OptionsPage: View {
    var state: AppState
    var controller: Controller
    @AppStorage("showInDock") private var showInDock = true
    @AppStorage("showCursor") private var showCursor = true
    @AppStorage("requireWake") private var requireWake = false
    @AppStorage("confirmRisky") private var confirmRisky = true
    @AppStorage("autoUpdate") private var autoUpdate = true
    @State private var launchAtLogin = LoginItem.enabled
    private let updater = Updater.shared

    private func note(_ t: String) -> some View { Text(t).font(.outfit(12)).foregroundStyle(Theme.muted) }

    var body: some View {
        FormPage(title: "Options", line: "How Cloudy behaves on your Mac.") {
            Section {
                Toggle("Ask me before sending, posting, deleting or buying", isOn: $confirmRisky)
                Toggle("Only start longer tasks when I say “Cloudy”", isOn: $requireWake)
                note("Turn the second one on if people talking nearby set it off.")
            } header: { SectionTitle(text: "Requests") }
            Section {
                Toggle("Open when I log in", isOn: $launchAtLogin).onChange(of: launchAtLogin) { LoginItem.set(launchAtLogin) }
                Toggle("Show Cloudy’s pointer", isOn: $showCursor).onChange(of: showCursor) { state.cursorVisible = showCursor }
                Toggle("Show in the Dock", isOn: $showInDock).onChange(of: showInDock) { NSApp.setActivationPolicy(showInDock ? .regular : .accessory) }
            } header: { SectionTitle(text: "On your Mac") }
            Section {
                Toggle("Update by itself", isOn: $autoUpdate)
                HStack {
                    Text(line).foregroundStyle(Theme.muted)
                    Spacer()
                    if case .ready = updater.status { Button("Restart now") { updater.install() }.buttonStyle(TintButtonStyle()) }
                    else { Button("Check now") { Task { await updater.check(asked: true) } }.buttonStyle(TintButtonStyle()).disabled(busy) }
                }
                note("New versions arrive in the background. Cloudy restarts when you’re not using it, and tells you what’s new.")
            } header: { SectionTitle(text: "Updates") }
            Section {
                HStack {
                    Text("Free and open source").foregroundStyle(Theme.muted)
                    Spacer()
                    Button("GitHub") { NSWorkspace.shared.open(URL(string: "https://github.com/i3sam/Cloudy")!) }.buttonStyle(TintButtonStyle())
                    Button("Open log") { NSWorkspace.shared.open(Log.url) }.buttonStyle(TintButtonStyle())
                }
            }
        }
    }

    private var busy: Bool { switch updater.status { case .checking, .downloading, .installing: return true; default: return false } }
    private var line: String {
        switch updater.status {
        case .idle: return "Cloudy \(AppInfo.version)"
        case .checking: return "Checking…"
        case .upToDate: return "Cloudy \(AppInfo.version) is the newest"
        case .downloading(let v, let p): return "Downloading \(v), \(Int(p * 100))%"
        case .ready(let v): return "Cloudy \(v) is ready"
        case .installing: return "Restarting…"
        case .failed(let why): return why
        }
    }
}

/// Which AI does the thinking. Three choices, one of them marked as the best for this Mac.
private struct BrainPage: View {
    var state: AppState
    var controller: Controller
    @AppStorage("provider") private var provider = Provider.chatgpt.rawValue
    @AppStorage("codexFast") private var fast = true
    @State private var key = ""
    @State private var busy = false

    /// "Your own key" is only switched on once a key is there, so Cloudy never ends up without an AI.
    @State private var adding: Provider?
    var p: Provider { adding ?? Provider(rawValue: provider) ?? .chatgpt }
    private static let withKeys: [Provider] = [.openai, .anthropic, .gemini, .openrouter]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                PageTitle(title: "AI", line: "Only used for bigger requests. Tabs, apps, volume and scrolling never need it.")
                HStack(spacing: 10) {
                    ChoiceCard(symbol: "bubble.left.and.text.bubble.right.fill", title: "ChatGPT", line: "The smartest. Uses the plan you already have.", picked: p == .chatgpt) { pick(.chatgpt) }
                    ChoiceCard(symbol: "desktopcomputer", title: "On this Mac", line: "Free and private. Nothing leaves your Mac.", picked: p == .ollama) { pick(.ollama) }
                    ChoiceCard(symbol: "key.fill", title: "Your own key", line: "OpenAI, Anthropic, Gemini or OpenRouter.", picked: p.needsKey) { if !p.needsKey { pick(.openai) } }
                }
                switch p {
                case .chatgpt: chatgpt
                case .ollama: LocalPanel()
                default: ownKey
                }
            }
            .padding(PageTitle.margin)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(PageSky())
        .onAppear { key = Keychain.get(p.rawValue) ?? "" }
    }

    private func pick(_ new: Provider) {
        key = Keychain.get(new.rawValue) ?? ""
        if new.needsKey, key.isEmpty { adding = new; return }
        adding = nil
        provider = new.rawValue
        if new == .chatgpt { Task { await controller.codex.prepare() } }
        controller.codex.warmThread()
    }

    private var chatgpt: some View {
        Panel {
            HStack(spacing: 14) {
                CloudBadge(mood: state.signedIn ? .happy : .idle, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.signedIn ? "Connected" : "One step to go").font(.outfit(17, .semibold))
                    Text(state.signedIn ? state.accountLabel : "Sign in with the ChatGPT account you already have.").font(.outfit(13.5)).foregroundStyle(Theme.muted)
                }
                Spacer()
                if state.signedIn { Button("Sign out") { Task { await controller.codex.signOut() } }.buttonStyle(TintButtonStyle()) }
                else {
                    Button(busy ? "Waiting…" : "Sign in") { busy = true; Task { _ = await controller.codex.signIn(); busy = false } }
                        .buttonStyle(HomeButtonStyle(strong: true)).disabled(busy)
                }
            }
            if state.signedIn, state.hasFastAnswers {
                Divider()
                Toggle("Fast answers (uses more of your plan)", isOn: $fast).font(.outfit(14)).toggleStyle(.switch).tint(Theme.sky500)
            }
        }
    }

    private var ownKey: some View {
        Panel {
            Picker("From", selection: Binding(get: { p }, set: { pick($0) })) { ForEach(Self.withKeys) { Text($0.short).tag($0) } }.pickerStyle(.segmented).labelsHidden()
            SecureField("Paste your \(p.short) key", text: $key).textFieldStyle(.roundedBorder).font(.outfit(14))
                .onChange(of: key) {
                    let now = p
                    guard key != (Keychain.get(now.rawValue) ?? "") else { return }
                    Keychain.set(now.rawValue, key)
                    if key.isEmpty { adding = now; provider = Provider.chatgpt.rawValue } else { adding = nil; provider = now.rawValue }
                }
            Text(key.isEmpty ? "Cloudy switches to it once you paste a key. It stays in this Mac’s Keychain." : "Saved in this Mac’s Keychain. Cloudy uses the best model for it.").font(.outfit(13)).foregroundStyle(Theme.muted)
        }
    }
}

private struct Panel<C: View>: View {
    @ViewBuilder var content: C
    var body: some View {
        VStack(alignment: .leading, spacing: 14) { content }
            .padding(18).frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(Theme.ink)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(.white)).shadow(color: Theme.skyText.opacity(0.1), radius: 10, y: 5)
    }
}

private struct ChoiceCard: View {
    let symbol: String, title: String, line: String, picked: Bool
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: symbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(picked ? .white : Theme.sky500)
                    Spacer()
                    if picked { Image(systemName: "checkmark.circle.fill").font(.system(size: 17)).foregroundStyle(.white) }
                }
                .frame(height: 20)
                Text(title).font(.outfit(16, .semibold))
                Text(line).font(.outfit(12.5)).opacity(picked ? 0.95 : 0.75).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .foregroundStyle(picked ? .white : Theme.ink)
            .padding(14).frame(maxWidth: .infinity, alignment: .topLeading).frame(height: 128)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(picked ? AnyShapeStyle(LinearGradient(colors: [Color(hex: 0x2F87DD), Color(hex: 0x1667B8)], startPoint: .top, endPoint: .bottom)) : AnyShapeStyle(.white)))
            .shadow(color: Theme.skyText.opacity(picked ? 0.25 : 0.1), radius: 9, y: 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(picked ? .isSelected : [])
    }
}

/// The AI on this Mac: the one that suits it, one button, and how much room is left for everything else.
private struct LocalPanel: View {
    private var local: LocalAI { .shared }
    @AppStorage("model.ollama") private var chosen = ""
    @State private var other = false
    @State private var removing: LocalModel?
    private let mac = LocalAI.machine

    private func has(_ m: LocalModel) -> Bool { local.onThisMac.contains(m.id) }
    private var inUse: String? { if case .ready(let n) = local.status { return n }; return nil }
    /// The one shown big: what you chose yourself, and otherwise the best one for this Mac.
    private var shown: LocalModel? { chosen.isEmpty ? mac.best : inUse.flatMap(LocalModel.named) ?? mac.best }
    private func gb(_ x: Double) -> String { "\(Int(x.rounded())) GB" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let best = mac.best { main(best) } else {
                Panel {
                    Text("ChatGPT is the better choice here").font(.outfit(17, .semibold))
                    Text("This Mac has \(Int(mac.memoryGB)) GB of memory. A good AI needs more than that, and it would slow everything else down.").font(.outfit(13.5)).foregroundStyle(Theme.muted)
                }
            }
            let others = mac.suggestions.filter { m in m.id != shown?.id }
            if !others.isEmpty { Panel { ForEach(others) { m in row(m); if m != others.last { Divider() } } } }
            DisclosureGroup("Use a different Ollama model", isExpanded: $other) {
                TextField("Its name, like qwen3.8:27b", text: $chosen).textFieldStyle(.roundedBorder).onSubmit { Task { await local.use(chosen) } }.padding(.top, 6)
                Text("It has to support both vision and tools. Leave it empty and Cloudy decides.").font(.outfit(12)).foregroundStyle(Theme.muted)
            }
            .font(.outfit(13)).foregroundStyle(Theme.muted).padding(.horizontal, 6)
        }
        .task { await local.refresh(); await local.warmUp() }
        .confirmationDialog("Remove \(removing?.name ?? "") from this Mac?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Remove", role: .destructive) { if let m = removing { Task { await local.remove(m.id) } } }
        } message: { Text("You can download it again later.") }
    }

    private func main(_ best: LocalModel) -> some View {
        let m = shown ?? best
        return Panel {
            HStack(alignment: .center, spacing: 14) {
                CloudBadge(mood: inUse == m.id ? .happy : .idle, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(!chosen.isEmpty && inUse == chosen && LocalModel.named(chosen) == nil ? chosen : m.name).font(.outfit(19, .semibold)).lineLimit(1)
                        if m == best { Text("Best for this Mac").font(.outfit(11.5, .medium)).foregroundStyle(Theme.skyText).padding(.horizontal, 9).frame(height: 21).background(Capsule().fill(Theme.sky100)).fixedSize() }
                    }
                    Text(sub(m)).font(.outfit(13.5)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                action(m)
            }
            if case .downloading(let p) = local.status { ProgressView(value: p).tint(Theme.sky500) }
            room(m)
            if !mac.isGoodForLocalAI {
                Text("Good for simple requests. For bigger ones, ChatGPT is much better on this Mac.").font(.outfit(13)).foregroundStyle(Theme.inkSoft)
            }
        }
    }

    private func sub(_ m: LocalModel) -> String {
        switch local.status {
        case .notRunning: return "First get Ollama, the free app that runs it."
        case .failed(let why): return why
        case .downloading(let p): return "Downloading, \(Int(p * 100))% of \(gb(LocalModel.named(local.pullingID ?? "")?.gb ?? m.gb)). You can keep working."
        case .ready(let n) where n == m.id: return "Ready. \(m.note)"
        case .ready(let n) where chosen == n: return "Your own choice, ready."
        case .ready(let n): return "\(m.note) Until then, Cloudy uses \(LocalModel.named(n)?.name ?? n)."
        case .checking: return "Checking…"
        case .noModel: return m.note
        }
    }

    @ViewBuilder private func action(_ m: LocalModel) -> some View {
        switch local.status {
        case .ready(let n) where n != m.id && n != chosen:
            if has(m) { Button("Use") { Task { await local.use("") } }.buttonStyle(HomeButtonStyle(strong: true)) }
            else { Button("Download · \(gb(m.gb))") { local.download(m) }.buttonStyle(HomeButtonStyle(strong: true)).fixedSize() }
        case .ready: Image(systemName: "checkmark.circle.fill").font(.system(size: 24)).foregroundStyle(Theme.success)
        case .downloading: Button("Cancel") { local.cancelDownload() }.buttonStyle(TintButtonStyle())
        case .notRunning:
            VStack(spacing: 6) {
                Button("Get Ollama") { NSWorkspace.shared.open(URL(string: "https://ollama.com/download")!) }.buttonStyle(HomeButtonStyle(strong: true))
                Button("I have it") { Task { await local.refresh() } }.buttonStyle(.plain).font(.outfit(12.5)).foregroundStyle(Theme.skyText)
            }
        case .checking: ProgressView().controlSize(.small)
        case .noModel: Button("Download · \(gb(m.gb))") { local.download(m) }.buttonStyle(HomeButtonStyle(strong: true)).fixedSize()
        case .failed: Button("Try again") { Task { await local.refresh() } }.buttonStyle(TintButtonStyle())
        }
    }

    /// How much the AI takes and how much stays yours.
    private func room(_ m: LocalModel) -> some View {
        VStack(spacing: 6) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.sky100)
                    Capsule().fill(Theme.skyButton).frame(width: max(12, g.size.width * m.memoryGB / mac.memoryGB))
                }
            }
            .frame(height: 12)
            HStack { Text("AI, \(gb(m.memoryGB))"); Spacer(); Text("\(Int((mac.memoryGB - m.memoryGB.rounded()))) GB stays free for your apps") }
                .font(.outfit(12.5)).foregroundStyle(Theme.muted)
        }
        .accessibilityElement(children: .combine)
    }

    private func row(_ m: LocalModel) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(m.heavy ? "Strongest" : m == mac.best ? "Best for this Mac" : "Lighter").font(.outfit(12)).foregroundStyle(Theme.skyText)
                Text(m.name).font(.outfit(15, .medium))
                Text(m.note).font(.outfit(12.5)).foregroundStyle(Theme.muted)
            }
            Spacer()
            if inUse == m.id { Text("In use").font(.outfit(13, .medium)).foregroundStyle(Theme.skyText) }
            else if has(m) {
                Button("Remove") { removing = m }.buttonStyle(.plain).font(.outfit(12.5)).foregroundStyle(Theme.muted)
                Button("Use") { Task { await local.use(m == mac.best ? "" : m.id) } }.buttonStyle(TintButtonStyle())
            } else { Button("Download · \(gb(m.gb))") { local.download(m) }.buttonStyle(TintButtonStyle()).disabled(local.pullingID != nil || local.status == .notRunning) }
        }
    }
}

private struct MemoryPage: View {
    let memory: MemoryStore
    let skills: SkillStore
    @State private var learned: [SkillStore.Skill] = []
    @State private var facts: [MemoryStore.Fact] = []
    @State private var newFact = ""
    @State private var sure = false
    var body: some View {
        FormPage(title: "Memory", line: "What Cloudy knows about you. It stays on this Mac.") {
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
            } header: { SectionTitle(text: "Things you told it") }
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
                HStack {
                    Text("Start over").foregroundStyle(Theme.muted)
                    Spacer()
                    Button("Forget everything") { sure = true }.buttonStyle(TintButtonStyle())
                }
            }
        }
        .onAppear(perform: reload)
        .confirmationDialog("Forget everything Cloudy knows about you?", isPresented: $sure) {
            Button("Forget everything", role: .destructive) { memory.forgetAll(); skills.forgetAll(); Log.clear(); reload() }
        } message: { Text("What you told it, what it learned and its history. This can’t be undone.") }
    }
    private func add() { guard !newFact.isEmpty else { return }; memory.remember(newFact); newFact = ""; reload() }
    private func reload() { facts = memory.facts; learned = skills.all }
}

private struct AccessPage: View {
    private let watcher = PermissionWatcher.shared
    var body: some View {
        FormPage(title: "Access", line: "What Cloudy needs to hear, see and click for you.") {
            Section {
                ForEach(Permission.allCases) { p in PermissionRow(permission: p, granted: watcher.granted[p] ?? false) }
            }
        }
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

extension SettingsWindow {
    /// For checking how the pages look without opening the window.
    static func preview(_ id: String, state: AppState, controller: Controller) -> some View {
        SettingsWindow(state: state, controller: controller).page(id)
    }
}
