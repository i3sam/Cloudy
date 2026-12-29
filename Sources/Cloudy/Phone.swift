import AppKit
import Carbon.HIToolbox
import CloudyCore

/// Your iPhone, through Apple's iPhone Mirroring. macOS sees that window as moving pictures only,
/// so Cloudy reads it by sight and uses it with the real mouse and keyboard.
@MainActor
enum Phone {
    /// iPhone Mirroring. A developer build can point this at a stand-in, so nobody's phone is needed for testing.
    nonisolated static let id: String = {
        let d = UserDefaults.standard
        return d.bool(forKey: "debugHook") ? d.string(forKey: "phoneApp") ?? "com.apple.ScreenContinuity" : "com.apple.ScreenContinuity"
    }()
    nonisolated static var isFront: Bool { NSWorkspace.shared.frontmostApplication?.bundleIdentifier == id }
    private static var app: NSRunningApplication? { NSRunningApplication.runningApplications(withBundleIdentifier: id).first }

    /// The iPhone's window (global points). Read fresh every time: it moves when it connects and when the phone turns.
    nonisolated static func frame() -> CGRect? {
        guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.processIdentifier else { return nil }
        return AX.listedWindow(pid)?.frame
    }

    /// Same screen, same place? A toolbar can slide out at the top without moving the phone's picture.
    nonisolated static func same(_ a: CGRect, _ b: CGRect) -> Bool { abs(a.minX - b.minX) < 2 && abs(a.maxX - b.maxX) < 2 && abs(a.maxY - b.maxY) < 2 }

    static func read() async -> [SeenText] {
        guard let f = frame() else { return [] }
        return await within(2.5) { await Sight.readScreen(Sight.display(at: f.center), region: f) } ?? []
    }

    // MARK: - Getting there

    /// Brings the iPhone to the front and waits until it's usable. Nil when it's ready, else what to tell the user.
    static func show() async -> String? {
        guard Sight.allowed else { return "Let me see your screen first: turn on Screen Recording" }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) ?? app?.bundleURL else { return "This Mac doesn't have iPhone Mirroring" }
        if !isFront {
            let c = NSWorkspace.OpenConfiguration(); c.activates = true
            _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: c)
        }
        let start = Date()
        var pressed = 0, calm = 0
        while Date().timeIntervalSince(start) < 20, !Task.isCancelled {
            guard isFront, let f = frame() else { app?.activate(); try? await Task.sleep(for: .milliseconds(200)); continue }
            let seen = await read()
            switch PhoneScreen.of(seen.map(\.text)) {
            case .needsYou(let why): return why
            case .waiting: calm = 0
            case .press(let name):
                calm = 0
                guard pressed < 2, let b = seen.first(where: { $0.text.lowercased() == name }) else { return "Your iPhone disconnected. Lock it, then ask me again" }
                pressed += 1
                await tap(b.frame.center)
                try? await Task.sleep(for: .seconds(1))
            case .ready:
                // Nothing written at all is a window still connecting, or a dark screen: give it a few looks.
                calm += seen.isEmpty ? 1 : 3
                if calm >= 6 || (calm >= 3 && same(f, frame() ?? .zero)) { return nil }
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return Task.isCancelled ? "Stopped" : "Your iPhone is taking too long to connect"
    }

    /// Home Screen ⌘1, App Switcher ⌘2, Spotlight ⌘3: iPhone Mirroring's own shortcuts, the same in every language.
    enum Button: String { case home = "cmd+1", switcher = "cmd+2", search = "cmd+3" }
    static func press(_ b: Button) async {
        guard isFront else { return }
        Keyboard.press(b.rawValue)
        await Sight.settle(least: 0.35, most: 1.2)
    }

    /// Finds an app with the iPhone's own search and taps it. Nil when it opened, else what went wrong.
    static func open(_ name: String, moved: (CGPoint) async -> Void) async -> String? {
        await press(.search)
        guard isFront, !Task.isCancelled else { return "The iPhone isn't in front any more" }
        // Whatever was searched last time is still in the box.
        Keyboard.press("cmd+a"); try? await Task.sleep(for: .milliseconds(60))
        Keyboard.press("delete"); try? await Task.sleep(for: .milliseconds(80))
        await type(name)
        for _ in 0..<6 {
            await Sight.settle(least: 0.3, most: 0.9)
            guard isFront, !Task.isCancelled, let f = frame() else { return "The iPhone isn't in front any more" }
            let seen = await read()
            guard let hit = PhoneScreen.result(name, in: seen, screen: f) else { continue }
            await moved(hit.frame.center)
            await tap(hit.frame.center)
            await Sight.settle(least: 0.6, most: 2)
            // Still the same search page? Then the tap didn't land.
            let now = await read()
            if PhoneScreen.result(name, in: now, screen: f)?.frame.center == hit.frame.center, now.count == seen.count { await tap(hit.frame.center); await Sight.settle(least: 0.6, most: 2) }
            return nil
        }
        return "“\(name)” isn't in the search results"
    }

    // MARK: - Touching it

    /// A finger: rests a moment before lifting, or the phone doesn't notice. Uses your mouse, then puts it back.
    static func tap(_ p: CGPoint, hold: Bool = false) async {
        guard isFront, let f = frame(), f.contains(p) else { return }
        let home = Mouse.location, src = CGEventSource(stateID: .hidSystemState)
        func post(_ t: CGEventType) {
            let e = CGEvent(mouseEventSource: src, mouseType: t, mouseCursorPosition: p, mouseButton: .left)
            if t != .mouseMoved { e?.setIntegerValueField(.mouseEventClickState, value: 1) }
            e?.post(tap: .cghidEventTap)
        }
        post(.mouseMoved); try? await Task.sleep(for: .milliseconds(50))
        post(.leftMouseDown); try? await Task.sleep(for: .milliseconds(hold ? 900 : 70))
        post(.leftMouseUp); try? await Task.sleep(for: .milliseconds(60))
        CGWarpMouseCursorPosition(home); CGAssociateMouseAndMouseCursorPosition(1)
        Log.write(String(format: "iPhone: %@ at %.0f,%.0f", hold ? "held" : "tapped", p.x, p.y))
    }

    /// Scrolls, and learns once whether this Mac's scroll direction reaches the phone the right way round.
    /// False when nothing on the phone moved.
    @discardableResult
    static func scroll(_ way: String, amount: String, at p: CGPoint?) async -> Bool {
        guard isFront, let f = frame() else { return false }
        let at = p ?? CGPoint(x: f.midX, y: f.minY + f.height * 0.55), home = Mouse.location
        defer { CGWarpMouseCursorPosition(home); CGAssociateMouseAndMouseCursorPosition(1) }
        let sideways = way == "left" || way == "right", length = sideways ? f.width : f.height
        let px = Int(length * (["little": 0.25, "fast": 1.5][amount] ?? 0.6)), sign = way == "up" || way == "left" ? -1 : 1
        let d = UserDefaults.standard
        // Learned separately for each “natural scrolling” setting, which turns the wheel around.
        let key = "phoneScrollFlipped" + (d.object(forKey: "com.apple.swipescrolldirection") as? Bool ?? true ? "" : ".classic")
        let known = d.object(forKey: key) as? Bool
        let before = known == nil && !sideways ? await read() : [], picture = await look(f)
        // The phone gets whatever is under the pointer, so it has to be there before the first event and after the last.
        Mouse.move(to: at); try? await Task.sleep(for: .milliseconds(60))
        func go(_ flipped: Bool) async {
            let n = sign * px * (flipped ? -1 : 1)
            await Scroller.wheel(across: sideways ? n : 0, down: sideways ? 0 : n, at: at)
            try? await Task.sleep(for: .milliseconds(150))
        }
        await go(known ?? false)
        if known == nil, !sideways {
            await Sight.settle(least: 0.3, most: 1.2)
            let after = await read()
            var flipped: Bool?
            if let moved = PhoneScreen.shift(from: before, to: after) {
                flipped = (moved > 0) != (sign > 0)
                if flipped == true { await go(true); await go(true) }
            } else {
                // At the end of the list one way: the other way tells which is which.
                await go(true)
                await Sight.settle(least: 0.3, most: 1.2)
                if let moved = PhoneScreen.shift(from: after, to: await read()) {
                    flipped = (moved > 0) == (sign > 0)
                    if flipped == false { await go(false) }
                }
            }
            if let flipped { d.set(flipped, forKey: key); Log.write("iPhone: scroll direction \(flipped ? "flipped" : "normal")") }
        }
        if amount == "edge" {
            for _ in 0..<14 where !Task.isCancelled && isFront {
                let a = await look(f)
                await go(d.bool(forKey: key))
                try? await Task.sleep(for: .milliseconds(200))
                if let c = Sight.change(a, await look(f)), c < 0.004 { break }
            }
        }
        for _ in 0..<4 {
            guard let c = Sight.change(picture, await look(f)) else { return true }
            if c > 0.004 { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        d.removeObject(forKey: key) // the end of the list, or the wrong way round: check again next time
        return false
    }
    private static func look(_ f: CGRect) async -> [UInt8]? { await Sight.thumbnail(Sight.display(at: f.center), region: f) }

    // MARK: - Typing

    /// Which key makes each character on the keyboard layout in use. The phone only understands keys, not text.
    private static func keymap() -> [Character: (CGKeyCode, Bool)] {
        guard let src = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) else { return [:] }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        var map: [Character: (CGKeyCode, Bool)] = [" ": (49, false)]
        data.withUnsafeBytes { b in
            guard let layout = b.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return }
            for shift in [false, true] {
                for code in 0..<UInt16(51) where ![36, 48, 49].contains(code) {
                    var dead: UInt32 = 0, n = 0, out = [UniChar](repeating: 0, count: 4)
                    guard UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), shift ? UInt32(shiftKey >> 8) : 0, UInt32(LMGetKbdType()),
                                         OptionBits(1 << kUCKeyTranslateNoDeadKeysBit), &dead, 4, &n, &out) == noErr, n == 1 else { continue }
                    let c = Character(String(utf16CodeUnits: out, count: 1))
                    if map[c] == nil { map[c] = (code, shift) }
                }
            }
        }
        return map
    }

    /// Types with real key presses. Emoji, other alphabets and long text go through the clipboard you share with your iPhone.
    static func type(_ text: String) async {
        let map = keymap()
        let plain = text.replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "‘", with: "'").replacingOccurrences(of: "“", with: "\"").replacingOccurrences(of: "”", with: "\"").replacingOccurrences(of: "—", with: "-")
        guard plain.count <= 400, plain.allSatisfy({ map[$0] != nil }) else { Keyboard.paste(text, restore: 4); try? await Task.sleep(for: .seconds(1.2)); return }
        let src = CGEventSource(stateID: .hidSystemState)
        func key(_ code: CGKeyCode, _ down: Bool, _ flags: CGEventFlags) {
            let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down)
            e?.flags = flags; e?.post(tap: .cghidEventTap)
        }
        for c in plain {
            guard isFront, !Task.isCancelled, let (code, shift) = map[c] else { return }
            if shift { key(56, true, .maskShift); try? await Task.sleep(for: .milliseconds(6)) }
            key(code, true, shift ? .maskShift : []); try? await Task.sleep(for: .milliseconds(9))
            key(code, false, shift ? .maskShift : [])
            if shift { key(56, false, []) }
            try? await Task.sleep(for: .milliseconds(9))
        }
    }
}
