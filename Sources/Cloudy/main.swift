import AppKit
import Carbon
import SwiftUI
import CloudyCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let state = AppState()
    lazy var controller = Controller(state: state)
    var island: IslandController!
    var cursor: CursorOverlay!
    lazy var settings = SettingsWindow(state: state, controller: controller)
    lazy var onboarding = OnboardingWindow(state: state, controller: controller)
    var statusItem: NSStatusItem!
    var hotKey: EventHotKeyRef?
    var lastEsc = Date.distantPast

    func applicationWillTerminate(_ note: Notification) { Updater.shared.installOnQuit() }

    func applicationDidFinishLaunching(_ note: Notification) {
        Theme.registerFonts()
        NSApp.setActivationPolicy(Self.showInDock ? .regular : .accessory)
        NSApp.mainMenu = Self.makeMainMenu()
        // Cloudy's look is light sky + white everywhere, even when macOS is in dark mode.
        NSApp.appearance = NSAppearance(named: .aqua)
        state.listeningEnabled = UserDefaults.standard.object(forKey: "listening") as? Bool ?? true
        if !state.listeningEnabled { state.phase = .muted }

        if let i = CommandLine.arguments.firstIndex(of: "--render-assets"), i + 1 < CommandLine.arguments.count {
            AssetRenderer.run(to: URL(fileURLWithPath: CommandLine.arguments[i + 1])); exit(0)
        }
        if let i = CommandLine.arguments.firstIndex(of: "--render-ui"), i + 1 < CommandLine.arguments.count {
            UIRenderer.run(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]), controller: controller, state: state); exit(0)
        }
        // For offline checks: does ChatGPT connect, and with which model. Sends nothing.
        if CommandLine.arguments.contains("--chatgpt-check") {
            Task { @MainActor in
                await controller.codex.prepare()
                print("\(state.accountLabel.isEmpty ? "not signed in" : state.accountLabel), \(state.brainStatus), model \(controller.codex.picked?.id ?? "none"), fast \(state.hasFastAnswers)"); exit(0)
            }
            return
        }
        // For offline checks: reads Cloudy's own window from the background, which once crashed it. Must print 0 controls. Shows nothing in front.
        if CommandLine.arguments.contains("--self-read") {
            let w = NSWindow(contentRect: CGRect(origin: .zero, size: SettingsWindow.size), styleMask: [.titled], backing: .buffered, defer: false)
            w.contentView = NSHostingView(rootView: SettingsWindow.preview("home", state: state, controller: controller))
            w.orderBack(nil)
            Task.detached(priority: .userInitiated) {
                func walk(_ el: AXUIElement, _ depth: Int) -> Int {
                    _ = AX.attr(el, kAXTitleAttribute) as String?; _ = AX.attr(el, kAXValueAttribute) as String?; _ = AX.frame(el); _ = AX.actions(el)
                    return depth > 45 ? 1 : AX.children(el).reduce(1) { $0 + walk($1, depth + 1) }
                }
                let end = Date().addingTimeInterval(20)
                var n = 0, rounds = 0
                while rounds < 300, Date() < end { n += walk(AX.app(getpid()), 0) - 1; rounds += 1; try? await Task.sleep(for: .milliseconds(10)) }
                print("self-read: \(rounds) rounds, \(n) controls"); exit(0)
            }
            return
        }
        // Reads what's open and what's playing, changes nothing, and writes numbers only (no titles).
        if let i = CommandLine.arguments.firstIndex(of: "--around"), i + 1 < CommandLine.arguments.count {
            let out = CommandLine.arguments[i + 1]
            Task { @MainActor in
                let t = Date(), tabs = Awareness.tabs(), ms = Date().timeIntervalSince(t) * 1000
                let e = await Perception.snapshot(withImage: false).elements
                let items = e.map { ($0.role, $0.label, Double($0.frame.midY)) }
                let text = "trusted \(AX.trusted), apps \(Awareness.apps().count), tabs \(tabs.count) in \(Int(ms)) ms, named \(tabs.filter { !$0.info.title.isEmpty }.count), showing \(tabs.filter(\.info.showing).count), with sound \(tabs.filter(\.info.sound).count), playing: \(Awareness.playing()), controls \(e.count), if asked to play: \(Playback.move(play: true, items)), to pause: \(Playback.move(play: false, items))\n"
                try? text.write(toFile: out, atomically: true, encoding: .utf8)
                exit(0)
            }
            return
        }
        // For offline checks: the exact instructions and tools the AI gets.
        if CommandLine.arguments.contains("--dump-ai") {
            let d = try? JSONSerialization.data(withJSONObject: ["prompt": AgentPrompt.base, "tools": Toolbox.definitions], options: [.prettyPrinted])
            FileHandle.standardOutput.write(d ?? Data()); exit(0)
        }
        // For offline checks: what this Mac can run, and one real answer from it. Touches nothing on screen.
        if CommandLine.arguments.contains("--local-check") {
            Task { @MainActor in
                let m = LocalAI.machine
                print("\(m.chip), \(m.memoryGB) GB, graphics \(m.gpuGB) GB, free now \(LocalAI.freeGB()) GB, kept free \(m.keptFreeGB) GB, best \(m.best?.id ?? "none")")
                do {
                    print("using", try await LocalAI.shared.model())
                    for (prompt, small) in [(AgentPrompt.local, true), (AgentPrompt.base, false)] {
                        let t = Date()
                        let r = try await LocalAI.shared.ask([["role": "system", "content": prompt], ["role": "user", "content": "Screen now:\nFront app: Finder\n[1] button Documents\n[2] button Downloads\n\nTask: open the downloads folder"]], APIBrain.tools(local: small))
                        print(small ? "short" : "full", String(format: "%.1fs", Date().timeIntervalSince(t)), ((r["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any]) ?? [:])
                    }
                } catch { print("failed:", error.localizedDescription) }
                exit(0)
            }
            return
        }
        if CommandLine.arguments.contains("--scroll-test") { ScrollTest.run(controller: controller); return }

        island = IslandController(state: state, controller: controller)
        ReaderController.shared = ReaderController()
        cursor = CursorOverlay(state: state)
        // Cloudy lives on screen, resting under the Island.
        state.cursorAnimate = false
        state.cursorPoint = AppState.homePoint
        state.cursorVisible = UserDefaults.standard.object(forKey: "showCursor") as? Bool ?? true
        setUpMenu()
        registerHotKey()
        watchEscape()
        controller.start()
        Updater.shared.start(state: state) { [weak self] in
            guard let self else { return true }
            return onboarding.isOpen || settings.isOpen || controller.isWorking
        }

        // Dock icon only while a window is open; back to a quiet menu-bar app after.
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if !Self.showInDock && !self.onboarding.isOpen && !self.settings.isOpen { NSApp.setActivationPolicy(.accessory) }
                }
            }
        }

        PermissionWatcher.shared.onChange = { [weak self] in
            guard let self else { return }
            // After a switch is flipped in System Settings, come back to the guide.
            self.onboarding.bringToFront()
            if Voice.authorized, self.state.listeningEnabled, !self.controller.voice.running { self.controller.voice.start() }
        }
        NotificationCenter.default.addObserver(forName: .openSettings, object: nil, queue: .main) { [weak self] n in
            let page = n.object as? String
            Task { @MainActor in self?.settings.show(page: page) }
        }

        for (name, locked) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            DistributedNotificationCenter.default().addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.controller.screenLocked(locked) }
            }
        }

        // Read each app's menus when you switch to it, so its commands work instantly by voice.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { n in
            let pid = (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.realPID
            Menus.learn(pid, after: 0.5)
            MainActor.assumeIsolated { StepAside.saw(n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication) }
        }
        StepAside.saw(NSWorkspace.shared.frontmostApplication)
        Menus.learn(after: 2)
        AX.limitWaiting()
        // Developer test hooks (off unless `defaults write com.i3sam.Cloudy debugHook -bool YES`):
        // let automated tests take a screenshot and send a command exactly as if it had been spoken.
        if UserDefaults.standard.bool(forKey: "debugHook") {
            DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.i3sam.cloudy.debug.snap"), object: nil, queue: .main) { _ in
                Task { await DebugSnap.capture() }
            }
            DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.i3sam.cloudy.debug.say"), object: nil, queue: .main) { [weak self] n in
                guard let text = n.object as? String else { return }
                MainActor.assumeIsolated { self?.controller.handle(text, typed: false) }
            }
            // A picture of one settings page, of our own window only, without taking over the screen.
            DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.i3sam.cloudy.debug.page"), object: nil, queue: .main) { [weak self] n in
                guard let page = n.object as? String else { return }
                Task { @MainActor in
                    guard let w = self?.settings.showQuietly(page: page) else { return }
                    try? await Task.sleep(for: .seconds(1))
                    await DebugSnap.capture(window: CGWindowID(w.windowNumber), as: "page-\(page).png")
                }
            }
            // "on" or "off": the same as the play and pause button.
            DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.i3sam.cloudy.debug.listen"), object: nil, queue: .main) { [weak self] n in
                let on = (n.object as? String) == "on"
                MainActor.assumeIsolated { self?.controller.setListening(on) }
            }
            // Runs one tool without the AI: {"name": "...", "args": {...}}. Result goes to tool.json next to the log.
            DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.i3sam.cloudy.debug.tool"), object: nil, queue: .main) { [weak self] n in
                guard let j = (n.object as? String)?.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: j) as? [String: Any],
                      let name = o["name"] as? String else { return }
                nonisolated(unsafe) let args = o["args"] as? [String: Any] ?? [:]
                Task { @MainActor in await self?.controller.debugTool(name, args) }
            }
            // A real mouse click at "x y" (top-left points), then the mouse goes back: tests our own buttons.
            DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.i3sam.cloudy.debug.click"), object: nil, queue: .main) { n in
                let v = ((n.object as? String) ?? "").split(separator: " ").compactMap { Double($0) }
                guard v.count == 2 else { return }
                let back = Mouse.location
                Mouse.move(to: CGPoint(x: v[0], y: v[1]))
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    Mouse.hardwareClick(at: CGPoint(x: v[0], y: v[1]))
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { Mouse.move(to: back) }
                }
            }
            // Writes Control Center's structure (closed, then open) to ax.txt, then closes it again.
            DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.i3sam.cloudy.debug.ax"), object: nil, queue: .main) { _ in
                var out = ""
                func line(_ el: AXUIElement) -> String {
                    var pid: pid_t = 0; AXUIElementGetPid(el, &pid)
                    let v: Any? = AX.attr(el, kAXValueAttribute)
                    return "\(NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "\(pid)") \(AX.attr(el, kAXRoleAttribute) as String? ?? "?") id=\(AX.attr(el, "AXIdentifier") as String? ?? "") t=\(AX.attr(el, kAXTitleAttribute) as String? ?? "") d=\(AX.attr(el, kAXDescriptionAttribute) as String? ?? "") v=\(v.map { "\($0)" } ?? "") \(AX.frame(el).map { "\($0)" } ?? "") \(AX.actions(el))"
                }
                func dump(_ el: AXUIElement, _ d: Int) { guard d < 14 else { return }; out += String(repeating: "  ", count: d) + line(el) + "\n"; AX.children(el).forEach { dump($0, d + 1) } }
                func hit(_ x: Double, _ y: Double) -> AXUIElement? { var h: AXUIElement?; AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(x), Float(y), &h); return h }
                let w = NSScreen.screens[0].frame.width
                var seen = Set<String>(), cc: AXUIElement?
                for x in stride(from: w - 6, to: w / 2, by: -10) {
                    guard let el = hit(x, 14) else { continue }
                    let l = line(el); if seen.insert(l).inserted { out += l + "\n" }
                    let id = ((AX.attr(el, "AXIdentifier") as String?) ?? "") + ((AX.attr(el, kAXDescriptionAttribute) as String?) ?? "")
                    if cc == nil, id.lowercased().replacingOccurrences(of: " ", with: "").contains("controlcent") { cc = el }
                }
                let file = Log.url.deletingLastPathComponent().appendingPathComponent("ax.txt")
                try? out.write(to: file, atomically: true, encoding: .utf8)
                guard let cc else { return }
                out += "press \(AX.perform(cc, kAXPressAction as String))\n"
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                    var pid: pid_t = 0; AXUIElementGetPid(cc, &pid)
                    out += "OPEN\n"; dump(AX.app(pid), 0)
                    for y in stride(from: 45.0, to: 660, by: 14) { for x in stride(from: w - 330, to: w - 5, by: 40) { if let el = hit(x, y) { let l = line(el); if seen.insert(l).inserted { out += "  @\(Int(x)),\(Int(y)) " + l + "\n" } } } }
                    _ = AX.perform(cc, kAXPressAction as String)
                    try? out.write(to: file, atomically: true, encoding: .utf8)
                }
            }
            // Simulated speech with real timing: words every 180 ms, "|" = a 0.6 s mid-sentence pause.
            DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.i3sam.cloudy.debug.speak"), object: nil, queue: .main) { [weak self] n in
                guard let text = n.object as? String else { return }
                MainActor.assumeIsolated { self?.simulateSpeech(text) }
            }
        }

        if !UserDefaults.standard.bool(forKey: "onboarded") || !AX.trusted || !Voice.authorized {
            onboarding.show()
        }
    }

    private func simulateSpeech(_ script: String) {
        let v = controller.voice
        var t = 0.0, said: [String] = []
        func at(_ d: Double, _ f: @escaping @MainActor () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + d) { MainActor.assumeIsolated { f() } }
        }
        for w in script.split(separator: " ") {
            if w == "|" {
                let s = said.joined(separator: " ")
                at(t + 0.4) { v.onPause?(s) }
                t += 0.6; continue
            }
            said.append(String(w))
            let s = said.joined(separator: " ")
            at(t) { v.onPartial?(s) }
            t += 0.18
        }
        let s = said.joined(separator: " ")
        at(t + 0.3 - 0.18) { v.onPause?(s) }
        at(t + (IntentParser.soundsFinished(Wake.split(s).rest) ? 0.75 : 1.0) - 0.18) { Log.write("heard: \(s)"); v.onUtterance?(s) }
    }

    static var showInDock: Bool { UserDefaults.standard.object(forKey: "showInDock") as? Bool ?? true }

    static func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        let appItem = NSMenuItem()
        main.addItem(appItem)
        let m = NSMenu(title: "Cloudy")
        m.addItem(withTitle: "About Cloudy", action: #selector(AppDelegate.openSettingsAbout), keyEquivalent: "")
        m.addItem(.separator())
        m.addItem(withTitle: "Check for Updates…", action: #selector(AppDelegate.checkForUpdates), keyEquivalent: "")
        m.addItem(withTitle: "Settings…", action: #selector(AppDelegate.openSettings), keyEquivalent: ",")
        m.addItem(withTitle: "Welcome Guide", action: #selector(AppDelegate.openOnboarding), keyEquivalent: "")
        m.addItem(.separator())
        m.addItem(withTitle: "Hide Cloudy", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        m.addItem(withTitle: "Quit Cloudy", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = m
        let edit = NSMenuItem()
        main.addItem(edit)
        let e = NSMenu(title: "Edit")
        e.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        e.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        e.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        e.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        e.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.submenu = e
        let win = NSMenuItem()
        main.addItem(win)
        let w = NSMenu(title: "Window")
        w.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        w.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        win.submenu = w
        return main
    }

    @objc func openSettingsAbout() { settings.show(page: "options") }

    /// Clicking Cloudy in Finder / Launchpad / the Dock while it runs.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !UserDefaults.standard.bool(forKey: "onboarded") || !AX.trusted || !Voice.authorized { onboarding.show() } else { settings.show() }
        return true
    }

    // MARK: Menu bar

    private func setUpMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = Self.menuBarIcon()
        let menu = NSMenu()
        menu.addItem(withTitle: "Type a Request…", action: #selector(typeRequest), keyEquivalent: " ").keyEquivalentModifierMask = [.control]
        let listen = NSMenuItem(title: "Listening", action: #selector(toggleListening), keyEquivalent: "")
        menu.addItem(listen)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        menu.addItem(withTitle: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
        menu.addItem(withTitle: "Welcome Guide", action: #selector(openOnboarding), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Cloudy", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.items.forEach { if $0.action != #selector(NSApplication.terminate(_:)) { $0.target = self } }
        menu.delegate = self
        statusItem.menu = menu
    }

    /// The little cloud, drawn as a template so it fits light and dark menu bars.
    static func menuBarIcon() -> NSImage {
        let size = CGSize(width: 22, height: 16)
        let img = NSImage(size: size, flipped: true) { rect in
            let k: CGFloat = 0.5
            let path = NSBezierPath()
            func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) {
                path.appendOval(in: CGRect(x: (x - 58) * k + 1 - r * k, y: (y - 32) * k + 1 - r * k, width: 2 * r * k, height: 2 * r * k))
            }
            circle(66, 49, 8); circle(78, 43, 10.5); circle(90, 48.5, 7.5)
            path.append(NSBezierPath(roundedRect: CGRect(x: 0 * k + 1, y: (46 - 32) * k + 1, width: 40 * k, height: 13 * k), xRadius: 6.5 * k, yRadius: 6.5 * k))
            NSColor.black.setFill()
            path.fill()
            // Eyes cut out
            NSGraphicsContext.current?.compositingOperation = .destinationOut
            NSBezierPath(roundedRect: CGRect(x: 8.6, y: 9.2, width: 1.7, height: 3), xRadius: 0.85, yRadius: 0.85).fill()
            NSBezierPath(roundedRect: CGRect(x: 13.4, y: 9.2, width: 1.7, height: 3), xRadius: 0.85, yRadius: 0.85).fill()
            return true
        }
        img.isTemplate = true
        return img
    }

    @objc func typeRequest() { island.beginTyping() }
    @objc func toggleListening() { controller.setListening(!state.listeningEnabled) }
    @objc func openSettings() { settings.show() }
    @objc func openOnboarding() { onboarding.show() }
    @objc func checkForUpdates() { settings.show(page: "home"); Task { await Updater.shared.check(asked: true) } }

    // MARK: Hotkey ⌃Space

    private func registerHotKey() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            Task { @MainActor in (NSApp.delegate as? AppDelegate)?.island.toggleTyping() }
            return noErr
        }, 1, &spec, nil, nil)
        let id = EventHotKeyID(signature: OSType(0x434C4456), id: 1) // 'CLDV'
        RegisterEventHotKey(UInt32(kVK_Space), UInt32(controlKey), id, GetApplicationEventTarget(), 0, &hotKey)
    }

    /// Esc twice quickly stops everything.
    private func watchEscape() {
        let handler: (NSEvent) -> Void = { [weak self] e in
            guard e.keyCode == 53, let self else { return }
            Task { @MainActor in
                let now = Date()
                if now.timeIntervalSince(self.lastEsc) < 0.5,
                   self.state.phase == .working || self.state.phase == .confirm || self.state.phase == .hearing {
                    self.controller.stopEverything()
                }
                self.lastEsc = now
            }
        }
        NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: handler)
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { handler($0); return $0 }
    }
}

extension AppDelegate: NSMenuDelegate {
    func menuWillOpen(_ menu: NSMenu) {
        menu.items.first { $0.action == #selector(toggleListening) }?.state = state.listeningEnabled ? .on : .off
    }
}

// MARK: - Debug snapshot of the whole screen, our windows included

import ScreenCaptureKit

enum DebugSnap {
    static func capture(window id: CGWindowID, as name: String) async {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false),
              let w = content.windows.first(where: { $0.windowID == id }) else { return }
        let config = SCStreamConfiguration()
        config.width = Int(w.frame.width * 2); config.height = Int(w.frame.height * 2); config.showsCursor = false; config.ignoreShadowsSingleWindow = true
        guard let img = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: w), configuration: config) else { return }
        try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: Log.url.deletingLastPathComponent().appendingPathComponent(name))
    }

    static func capture() async {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let d = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? content.displays.first else { return }
        let config = SCStreamConfiguration()
        config.width = d.width * 2; config.height = d.height * 2; config.showsCursor = true
        guard let img = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(display: d, excludingWindows: []), configuration: config) else { return }
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Cloudy/snap.png")
        try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: url)
    }
}

// MARK: - Scroll self-test (cloudy --scroll-test)

@MainActor
enum ScrollTest {
    static let out = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Cloudy/scrolltest.txt")
    static func say(_ s: String) {
        let line = "SCROLLTEST " + s + "\n"
        if let h = try? FileHandle(forWritingTo: out) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() }
        else { try? Data(line.utf8).write(to: out) }
    }
    static func run(controller: Controller) {
        let steps: [(String, Double)] = [
            ("scroll down", 1.6), ("scroll down", 1.6), ("scroll up a little", 1.4), ("scroll down fast", 1.6),
            ("go to the bottom", 1.6), ("go to the top", 1.6), ("scroll down 3 times", 3.8),
            ("keep scrolling", 2.0), ("stop scrolling", 1.0), ("go to the top", 1.2),
        ]
        say("trusted=\(AX.trusted)")
        var i = 0
        func next() {
            guard i < steps.count else { say("done"); DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { NSApp.terminate(nil) }; return }
            let (said, wait) = steps[i]; i += 1
            guard let intents = IntentParser.parse(said) else { say("unparsed \(said)"); next(); return }
            say(String(format: "step %.3f %@", Date().timeIntervalSince1970, said))
            controller.instant.run(intents) { out in
                say(String(format: "end %.3f %@ ok=%d", Date().timeIntervalSince1970, out.label, out.ok ? 1 : 0))
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { next() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { next() }
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
