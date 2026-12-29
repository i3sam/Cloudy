import AppKit
import CloudyCore

/// Runs parsed commands locally. No network, no AI: milliseconds.
/// Cloudy's cursor flies to what it's acting on, app by app.
@MainActor
final class InstantRunner {
    let state: AppState
    lazy var pointer = Pointer(state: state)
    private var lastNewTab = Date.distantPast
    /// The AI opened a tab itself: the next address belongs in it.
    func openedTab() { lastNewTab = Date() }
    var showCursor: Bool { UserDefaults.standard.object(forKey: "showCursor") as? Bool ?? true }

    init(state: AppState) { self.state = state }

    struct Outcome {
        var ok: Bool
        var label: String
        /// The command couldn't be done locally; let the AI handle the user's words.
        var needsAI = false
        static func done(_ l: String) -> Outcome { Outcome(ok: true, label: l) }
        static func failed(_ l: String) -> Outcome { Outcome(ok: false, label: l) }
        static func handoff(_ l: String) -> Outcome { Outcome(ok: false, label: l, needsAI: true) }
    }

    /// Runs a chain like [newTab, openURL] one after another.
    func run(_ intents: [Intent], completion: @escaping (Outcome) -> Void) {
        var rest = intents
        var last = Outcome.done("Done")
        func next() {
            guard !rest.isEmpty else { completion(last); return }
            let intent = rest.removeFirst()
            execute(intent) { out in
                if !out.ok { completion(out); return }
                last = out
                if rest.isEmpty { next() } else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { next() } }
            }
        }
        next()
    }

    lazy var slider = ControlCenterSlider(pointer: pointer)

    // MARK: - One command

    func execute(_ intent: Intent, _ done: @escaping (Outcome) -> Void) {
        let label = intent.doneLabel
        let ok = { done(.done(label)) }
        func key(_ combo: String) { Keyboard.press(combo); ok() }
        /// The cursor flies to the button and it happens as it lands (never more than 0.28 s).
        func flyKey(_ names: [String], _ combo: String) {
            if showCursor, let r = AXFind.toolbarButton(names) { pointer.fly(to: r.center, label: label) { key(combo) } } else { key(combo) }
        }
        /// The cursor drags the slider in Control Center; if it can't, the volume is just set.
        func volume(_ change: LevelChange) {
            func level(_ now: Int) -> Int { switch change { case .set(let v): return max(0, min(100, v)); case .by(let d): return max(0, min(100, now + d)) } }
            guard let before = SystemControl.volume() else { done(.failed("This speaker's volume can't be changed from the Mac")); return }
            let goal = level(before)
            let finish = {
                // Make sure it's exact, and audible.
                if let now = SystemControl.setVolume(goal) { done(.done("Volume \(now)%")) } else { done(.failed("Couldn't change the volume")) }
            }
            guard showCursor else { finish(); return }
            slider.move(.volume, to: { _ in Double(goal) / 100 }) { _ in finish() }
        }
        func brightness(_ change: LevelChange) {
            slider.move(.brightness, to: { now in switch change { case .set(let v): return Double(v) / 100; case .by(let d): return now + Double(d) / 100 } }) { end in
                if let end { done(.done("Brightness \(Int((end * 100).rounded()))%")) } else { done(.failed("Couldn't find the brightness slider")) }
            }
        }
        /// Make sure a browser is in front first.
        func inBrowser(_ body: @escaping () -> Void) {
            Browser.activate { found in
                guard found else { done(.failed("Couldn't find a browser")); return }
                body()
            }
        }

        switch intent {
        // Tabs: work app by app
        case .newTab:
            inBrowser { [self] in
                lastNewTab = Date()
                flyKey(["New Tab", "Create a new tab", "New tab"], "cmd+t")
            }
        case .closeTab:
            // Show which tab is going, then close it.
            let close = { [self] in
                if showCursor, let t = AXFind.tabs(in: AXFind.frontWindow()).first(where: { $0.selected }) { pointer.fly(to: t.frame.center) { key("cmd+w") } } else { key("cmd+w") }
            }
            if AppProfile.frontHasTabs { close() } else { inBrowser { close() } }
        case .reopenTab: inBrowser { key("cmd+shift+t") }
        case .nextTab:
            if AppProfile.frontHasTabs { step(1, "cmd+shift+]", ok) } else { inBrowser { [self] in step(1, "ctrl+tab", ok) } }
        case .previousTab:
            if AppProfile.frontHasTabs { step(-1, "cmd+shift+[", ok) } else { inBrowser { [self] in step(-1, "ctrl+shift+tab", ok) } }
        case .goToTab(let n):
            switch AppProfile.tabKeys(AppProfile.frontID) {
            case .cmdNumber: goToTab(n, modifier: "cmd", ok)
            case .ctrlNumber: key(n == 0 ? "ctrl+0" : "ctrl+\(n)")
            case .none: inBrowser { [self] in goToTab(n, modifier: "cmd", ok) }
            }
        case .back: flyKey(["Back"], "cmd+[")
        case .forward: flyKey(["Forward"], "cmd+]")
        case .reload: flyKey(["Reload", "Reload this page", "Reload page"], "cmd+r")
        case .zoomIn: key("cmd+=")
        case .zoomOut: key("cmd+-")
        case .find(let text):
            Keyboard.press("cmd+f")
            if let text {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { Keyboard.type(text); done(.done("Find “\(text)”")) }
            } else { ok() }
        case .openURL(let raw): openSite(raw, done)
        case .playVideo(let q):
            state.phase = .working; state.step = "Finding it on YouTube"; state.taskStart = state.taskStart ?? Date()
            finding?.cancel()
            finding = Task { @MainActor [self] in
                let top = await Self.topVideo(q)
                guard !Task.isCancelled else { return }
                state.taskStart = nil
                if let top {
                    openURL("https://www.youtube.com/watch?v=" + top.id)
                    done(.done("Playing " + (top.title.isEmpty ? q : String(top.title.prefix(60)))))
                } else {
                    openURL(IntentParser.searchURL(onSite: "https://www.youtube.com", q)!)
                    done(.done("Here’s what YouTube has. Pick one"))
                }
            }
        case .search(let q):
            var c = URLComponents(string: "https://www.google.com/search")!
            c.queryItems = [URLQueryItem(name: "q", value: q)]
            openURL(c.url!.absoluteString); ok()

        // Apps, folders & windows
        case .openApp(let name), .switchTo(let name):
            if let folder = KnownFolder.match(name) { openFolder(folder); done(.done("Opened \(folder.title)")); return }
            // Context first: if it's not an app's exact name but it's on screen in this app, open that.
            if AppIndex.shared.running(name) == nil, AppIndex.shared.findExact(name) == nil, let hit = AXFind.named(name) {
                clickElement(hit, open: true, label: "Opened \(hit.2 == "AXLink" ? name : name.capitalized)", done)
                return
            }
            if let running = AppIndex.shared.running(name) {
                activate(running, name: name, done)
            } else if let url = AppIndex.shared.find(name) {
                let appName = url.deletingPathExtension().lastPathComponent
                let open = {
                    let config = NSWorkspace.OpenConfiguration()
                    config.activates = true
                    NSWorkspace.shared.openApplication(at: url, configuration: config) { _, err in
                        DispatchQueue.main.async { if err != nil { done(.failed("Couldn't open \(appName)")) } }
                    }
                    // macOS takes a moment to launch an app; tell the user right away.
                    done(.done("Opening \(appName)…"))
                }
                open()
                if showCursor, let r = AXFind.dockIcon(for: url.deletingPathExtension().lastPathComponent) {
                    pointer.fly(to: r.center, label: "Opening \(appName)") {}
                }
            } else if let site = IntentParser.siteURL(name) {
                openSite(site, done)
            } else {
                done(.handoff("No app called “\(name)”"))
            }
        case .quitApp(let name):
            // Only ever quit an app we're sure about, and always ask first.
            // "Close Reddit" while you're in a browser means the Reddit tab, not an app.
            if let name, AppIndex.shared.running(name) == nil,
               Browser.bundleIDs.contains(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""),
               let tab = AXFind.tabNamed(name) {
                let label = name.lowercased().contains("tab") ? "Closed \(name.capitalized)" : "Closed \(name.capitalized) tab"
                if tab.selected { Keyboard.press("cmd+w"); done(.done(label)); return }
                let close = {
                    AX.perform(tab.element, kAXPressAction)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { Keyboard.press("cmd+w"); done(.done(label)) }
                }
                if showCursor { pointer.fly(to: tab.frame.center, label: label) { close() } } else { close() }
                return
            }
            let target: NSRunningApplication?
            if let name { target = AppIndex.shared.running(name) } else { target = NSWorkspace.shared.frontmostApplication }
            // Never hand a quit to the AI: if it isn't clearly open, do nothing.
            guard let target else { done(.failed("“\((name ?? "").capitalized)” isn't open")); return }
            guard target.bundleIdentifier != Bundle.main.bundleIdentifier else { done(.failed("Say “quit Cloudy” from the menu bar")); return }
            let appName = target.localizedName ?? "this app"
            ask("Quit \(appName)?") { yes in
                guard yes else { done(.done("Kept \(appName) open")); return }
                target.terminate()
                // Some apps refuse while a dialog is open: say so instead of claiming success.
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    if target.isTerminated { done(.done("Quit \(appName)")) } else { done(.failed("\(appName) didn't close — check for a dialog")) }
                }
            }
        case .newWindow: key("cmd+n")
        case .closeWindow: key("cmd+w")
        case .minimize: key("cmd+m")
        case .fullScreen: key("ctrl+cmd+f")
        case .hideApp: key("cmd+h")
        case .missionControl: key("ctrl+up")

        // Scrolling
        case .scroll(let req):
            let target = Self.scrollTarget()
            // Scroll right away; Cloudy flies over at the same time.
            if showCursor { pointer.fly(to: target.point ?? Mouse.location, click: false, label: req.label) {} }
            scroll(req, target: target) { done(.done($1)) }
        case .stopScrolling: Scroller.shared.stop(); ok()

        // System
        case .volumeUp: volume(.by(15))
        case .volumeDown: volume(.by(-15))
        case .changeVolume(let d): volume(.by(d))
        case .setVolume(let v): volume(.set(v))
        case .brightness(let c): brightness(c)
        case .info(let i): Task { done(await QuickInfo.show(i)) }
        case .mute: SystemControl.setMuted(true); ok()
        case .unmute: SystemControl.setMuted(false); ok()
        case .darkMode(let on):
            DispatchQueue.global(qos: .userInitiated).async {
                let worked = SystemControl.setDarkMode(on)
                DispatchQueue.main.async { worked ? ok() : done(.failed("Allow Cloudy to control System Events")) }
            }
        case .playPause: MediaKey.tap(MediaKey.play); ok()
        case .nextTrack: MediaKey.tap(MediaKey.next); ok()
        case .previousTrack: MediaKey.tap(MediaKey.previous); ok()
        case .screenshot: _ = SystemControl.screenshot(); ok()
        case .lockScreen: key("ctrl+cmd+q")

        // Editing
        case .typeText(let t):
            if Phone.isFront { Task { await Phone.type(t); ok() } } else { Keyboard.type(t); ok() }
        case .click(let name):
            // A page that just loaded may still be building its accessibility tree: look again briefly.
            findNamed(name, tries: Browser.frontmostIsBrowser ? 5 : 2) { [self] hit in
            if let hit {
                let shown: String = AX.attr(hit.0, kAXTitleAttribute) ?? AX.attr(hit.0, kAXDescriptionAttribute) ?? name
                if case .confirm(let q) = Safety.checkClick(label: shown, role: hit.2) {
                    ask(q) { [self] yes in
                        if yes { clickElement(hit, open: false, label: label, done) } else { done(.done("Didn't click")) }
                    }
                } else { clickElement(hit, open: false, label: label, done) }
            }
            else { clickSeen(name, label: label, done) }
            }
        case .reply(let text): reply(text, done)
        case .pressKeys(let k): Keyboard.press(k) ? ok() : done(.failed("Unknown key “\(k)”"))
        case .copy:
            // Nothing selected? Then “copy this” means something on screen: the AI finds it and copies it.
            let before = NSPasteboard.general.changeCount
            Keyboard.press("cmd+c")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                NSPasteboard.general.changeCount != before ? ok() : done(.handoff("Nothing selected"))
            }
        case .paste: key("cmd+v")
        case .cut: key("cmd+x")
        case .undo: key("cmd+z")
        case .redo: key("cmd+shift+z")
        case .selectAll: key("cmd+a")
        case .save: key("cmd+s")
        case .stop: ok()
        }
    }

    private func activate(_ app: NSRunningApplication, name: String, _ done: @escaping (Outcome) -> Void) {
        let label = "Opened \(app.localizedName ?? name.capitalized)"
        let go = {
            AppSwitcher.bringToFront(app) { front in
                front ? done(.done(label)) : done(.failed("\(app.localizedName ?? name) didn't come to the front"))
            }
        }
        go()
        if showCursor, let r = AXFind.dockIcon(for: app.localizedName ?? name) {
            pointer.fly(to: r.center, label: "Opening \(app.localizedName ?? name.capitalized)") {}
        }
    }

    /// The cursor flies to the tab and clicks it. The shortcut is only the backup.
    private func goToTab(_ n: Int, modifier: String, _ ok: @escaping () -> Void) {
        let combo = "\(modifier)+\(n == 0 ? 9 : n)"
        if showCursor, let t = AXFind.tab(n) { clickTab(t, backup: combo, ok) } else { Keyboard.press(combo); ok() }
    }

    /// The tab beside the current one (wraps around).
    private func step(_ d: Int, _ combo: String, _ ok: @escaping () -> Void) {
        let all = showCursor ? AXFind.tabs(in: AXFind.frontWindow()) : []
        guard all.count > 1, let i = all.firstIndex(where: { $0.selected }) else { Keyboard.press(combo); ok(); return }
        clickTab(all[(i + d + all.count) % all.count], backup: combo, ok)
    }

    private func clickTab(_ t: AXFind.Tab, backup: String?, _ ok: @escaping () -> Void) {
        pointer.fly(to: t.frame.center) {
            if !AX.perform(t.element, kAXPressAction as String), let backup { Keyboard.press(backup) }
            ok()
        }
    }

    // MARK: - YouTube

    /// So "stop" also stops a search that's still running.
    var finding: Task<Void, Never>?

    /// The first result, read straight from YouTube's results page, only as far as needed. No clicking around.
    static func topVideo(_ q: String) async -> (id: String, title: String)? {
        guard let s = IntentParser.searchURL(onSite: "https://www.youtube.com", q), let url = URL(string: s) else { return nil }
        var r = URLRequest(url: url, timeoutInterval: 5)
        r.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        r.setValue("en", forHTTPHeaderField: "Accept-Language")
        let request = r, t = Date()
        let found: (id: String, title: String)?? = await within(6) {
            guard let (bytes, _) = try? await URLSession(configuration: .ephemeral).bytes(for: request) else { return nil }
            var data = Data(), next = 200_000
            do {
                for try await b in bytes {
                    data.append(b)
                    if data.count == next {
                        next += 100_000
                        if let v = VideoRequest.top(in: String(decoding: data, as: UTF8.self)) { return v }
                    }
                }
            } catch { return nil }
            return VideoRequest.top(in: String(decoding: data, as: UTF8.self))
        }
        Log.write(String(format: "youtube: %@ in %.0f ms", (found ?? nil)?.id ?? "nothing", Date().timeIntervalSince(t) * 1000))
        return found ?? nil
    }

    // MARK: - Sites

    /// "Open YouTube": if it's already open in a tab, go there. Otherwise open it.
    func openSite(_ raw: String, _ done: @escaping (Outcome) -> Void) {
        let site = IntentParser.siteName(forHome: raw)
        let name = site.map { $0.count <= 1 ? $0.uppercased() : IntentParser.properName($0) } ?? raw
        if let searched = IntentParser.searchedSite(raw) { openURL(raw); done(.done(searched)); return }
        // "Open a new tab and go to YouTube" means a new one.
        guard let site, Date().timeIntervalSince(lastNewTab) > 20, let (app, window, tab) = AXFind.openTab(site: site) else {
            openURL(raw); done(.done("Opened \(name)")); return
        }
        let go = { [self] in
            if tab.selected { done(.done(name)); return }
            // Its place on screen is only right once the window is up.
            var t = tab; if let f = AX.frame(tab.element) { t.frame = f }
            clickTab(t, backup: nil) { done(.done("Went to \(name)")) }
        }
        if (AX.attr(window, kAXMinimizedAttribute) as Bool?) == true { AX.set(window, kAXMinimizedAttribute, kCFBooleanFalse) }
        let isFrontWindow = app.realPID == NSWorkspace.shared.frontmostApplication?.realPID
            && AXFind.frontWindow().map { CFEqual($0, window) } == true
        if isFrontWindow { go(); return }
        AX.perform(window, kAXRaiseAction as String)
        AppSwitcher.bringToFront(app) { _ in AX.perform(window, kAXRaiseAction as String); go() }
    }

    /// Flies to an on-screen element and clicks it the most reliable way for that app.
    private func clickElement(_ hit: (AXUIElement, CGRect, String), open: Bool, label: String, _ done: @escaping (Outcome) -> Void) {
        let (el, rect, role) = hit
        let point = rect.width > 400 ? CGPoint(x: rect.minX + 40, y: rect.midY) : rect.center
        let act = {
            let pressable = AX.actions(el).contains(kAXPressAction as String)
            let isFinder = AppProfile.frontID == "com.apple.finder"
            if isFinder && open {
                // Finder: select the item, then open it.
                Mouse.click(at: point)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { Keyboard.press("cmd+down") }
            } else if pressable && ["AXButton", "AXLink", "AXMenuItem", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXTab"].contains(role) {
                if !AX.perform(el, kAXPressAction as String) { Mouse.click(at: point) }
            } else {
                Mouse.click(at: point)
            }
            done(.done(label))
        }
        if showCursor { pointer.fly(to: point, label: label) { act() } } else { act() }
    }

    /// The app doesn't describe it, but it's written on screen: click the words themselves.
    private func clickSeen(_ name: String, label: String, _ done: @escaping (Outcome) -> Void) {
        let miss = Outcome.handoff("Couldn't see “\(name)”")
        guard Sight.allowed, let win = AX.focusedWindowFrame() else { done(miss); return }
        Task { @MainActor in
            let app = NSWorkspace.shared.frontmostApplication?.realPID, title = AX.frontTitle
            guard let seen = await within(1.5, { await Sight.readScreen(Sight.display(at: win.center), region: win) }),
                  let hit = ScreenMatch.find(name, in: seen) else { done(miss); return }
            // The page or app changed while reading: those positions mean nothing now.
            guard NSWorkspace.shared.frontmostApplication?.realPID == app, AX.frontTitle == title, AX.focusedWindowFrame() == win else { done(miss); return }
            let click = { [self] in pointer.fly(to: hit.frame.center, label: label) { Mouse.click(at: hit.frame.center); done(.done(label)) } }
            let verdict = Safety.checkClick(label: hit.text, role: nil)
            if case .confirm(let q) = verdict == .allow ? Safety.checkTap(label: hit.text, place: Place.current()) : verdict {
                ask(q) { yes in if yes { click() } else { done(.done("Didn't click")) } }
            } else { click() }
        }
    }

    // MARK: - Replies

    /// Types the reply into the open chat's message box, then asks before sending.
    func reply(_ text: String, _ done: @escaping (Outcome) -> Void) {
        guard let (field, rect) = AXFind.chatInput() else { done(.handoff("Couldn't find the message box")); return }
        pointer.fly(to: CGPoint(x: rect.minX + min(60, rect.width / 3), y: rect.midY), label: "Typing your reply") { [self] in
            if !AX.set(field, kAXFocusedAttribute, kCFBooleanTrue) { Mouse.click(at: rect.center) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [self] in
                Keyboard.type(text)
                ask("Send “\(text.prefix(40))”?") { send in
                    if send { Keyboard.press("return"); done(.done("Sent")) } else { done(.done("Typed, not sent")) }
                }
            }
        }
    }

    /// One-line question in the Island. Voice “yes/no” or the buttons answer it.
    func findNamed(_ name: String, tries: Int, _ found: @escaping ((AXUIElement, CGRect, String)?) -> Void) {
        if let hit = AXFind.named(name) { found(hit); return }
        guard tries > 1 else { found(nil); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [self] in findNamed(name, tries: tries - 1, found) }
    }

    func ask(_ question: String, _ answer: @escaping (Bool) -> Void) {
        state.confirmQuestion = question
        state.phase = .confirm
        state.cursorMood = .wide
        state.confirmHandler = { [weak self] yes in
            self?.state.confirmHandler = nil
            self?.state.phase = .idle
            answer(yes)
        }
    }

    // MARK: - Folders

    func openFolder(_ f: KnownFolder) {
        if AppProfile.frontID == "com.apple.finder", let k = f.finderShortcut {
            Keyboard.press(k)
        } else {
            NSWorkspace.shared.open(f.url)
        }
    }

    // MARK: - URLs

    func openURL(_ raw: String) {
        var s = raw.trimmingCharacters(in: .whitespaces)
        if !s.contains("://") { s = "https://" + s }
        guard let url = URL(string: s) else { return }
        // Just opened a tab, or looking at a blank one? Load it right there.
        if Browser.frontmostIsBrowser, Date().timeIntervalSince(lastNewTab) < 20 || AXFind.frontTabIsBlank() {
            lastNewTab = .distantPast
            Keyboard.press("cmd+l")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                Keyboard.paste(url.absoluteString)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { Keyboard.press("return") }
            }
            return
        }
        // Otherwise open it in the browser you're already using, as a new tab.
        if Browser.frontmostIsBrowser, let app = NSWorkspace.shared.frontmostApplication, let appURL = app.bundleURL {
            NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Scrolling

    /// Where to scroll: the mouse if it is over the front window, else the window's centre.
    static func scrollTarget() -> (point: CGPoint?, viewport: Double) {
        let mouse = Mouse.location
        guard let win = AX.focusedWindowFrame(), win.height > 80 else { return (nil, 800) }
        let chrome: Double = Browser.frontmostIsBrowser ? 88 : 30
        let viewport = max(200, Double(win.height) - chrome)
        if win.insetBy(dx: 4, dy: 4).contains(mouse), mouse.y > win.minY + chrome { return (nil, viewport) }
        return (CGPoint(x: win.midX, y: win.minY + chrome + (win.height - chrome) / 2), viewport)
    }

    func scroll(_ req: ScrollRequest, target: (point: CGPoint?, viewport: Double)? = nil, _ done: @escaping (Bool, String) -> Void) {
        let target = target ?? Self.scrollTarget()
        switch req.amount {
        case .continuous:
            Scroller.shared.continuous(direction: req.direction, at: target.point)
            done(true, req.label)
        case .edge:
            let role = AX.focusedElementRole() ?? ""
            let inText = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"].contains(role)
            if Browser.frontmostIsBrowser && !inText {
                Keyboard.press(req.direction == .down ? "cmd+down" : "cmd+up")
                done(true, req.label)
            } else {
                // A quick burst large enough to reach the end of any page.
                let frames = Array(repeating: (req.direction == .down ? 1 : -1) * Int(target.viewport * 3), count: 20)
                let plan = ScrollPlan(frames: frames, frameInterval: ScrollPlanner.frameInterval, repeatPause: 0, repeats: 1)
                Scroller.shared.run(plan, at: target.point) { done(true, req.label) }
            }
        default:
            let plan = ScrollPlanner.plan(req, viewportHeight: target.viewport)
            Scroller.shared.run(plan, at: target.point) { done(true, req.label) }
        }
    }
}

/// Folders people ask for by name.
struct KnownFolder {
    let title: String
    let url: URL
    let finderShortcut: String?

    static func match(_ spoken: String) -> KnownFolder? {
        var q = spoken.lowercased()
        for w in ["my ", "the "] where q.hasPrefix(w) { q = String(q.dropFirst(w.count)) }
        for w in [" folder", " directory"] where q.hasSuffix(w) { q = String(q.dropLast(w.count)) }
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        switch q {
        case "downloads", "download": return .init(title: "Downloads", url: home.appendingPathComponent("Downloads"), finderShortcut: "cmd+opt+l")
        case "desktop": return .init(title: "Desktop", url: home.appendingPathComponent("Desktop"), finderShortcut: "cmd+shift+d")
        case "documents", "docs": return .init(title: "Documents", url: home.appendingPathComponent("Documents"), finderShortcut: "cmd+shift+o")
        case "applications", "apps": return .init(title: "Applications", url: URL(fileURLWithPath: "/Applications"), finderShortcut: "cmd+shift+a")
        case "home", "home folder": return .init(title: "Home", url: home, finderShortcut: "cmd+shift+h")
        case "icloud", "icloud drive": return .init(title: "iCloud Drive", url: home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs"), finderShortcut: "cmd+shift+i")
        case "recents", "recent files": return .init(title: "Recents", url: home, finderShortcut: "cmd+shift+f")
        case "pictures", "photos folder": return .init(title: "Pictures", url: home.appendingPathComponent("Pictures"), finderShortcut: nil)
        case "music folder": return .init(title: "Music", url: home.appendingPathComponent("Music"), finderShortcut: nil)
        case "movies", "videos": return .init(title: "Movies", url: home.appendingPathComponent("Movies"), finderShortcut: nil)
        case "utilities": return .init(title: "Utilities", url: URL(fileURLWithPath: "/Applications/Utilities"), finderShortcut: "cmd+shift+u")
        case "airdrop": return .init(title: "AirDrop", url: home, finderShortcut: "cmd+shift+r")
        default: return nil
        }
    }
}
