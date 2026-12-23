import AppKit
import CloudyCore

/// Cloudy's own pointer: flies from beside your mouse to the target in an arc,
/// acts there, then glides back. Your real mouse never moves.
@MainActor
final class Pointer {
    let state: AppState
    private var flight = 0

    init(state: AppState) { self.state = state }

    /// Flies to `p` (global, top-left). `arrive` runs the moment it lands.
    func fly(to p: CGPoint, click: Bool = true, label: String? = nil, arrive: @escaping () -> Void) {
        flight += 1
        let id = flight
        let time = state.cursorVisible ? CompanionModel.shared.flightTime(to: p) : 0
        state.cursorAnimate = true
        state.cursorAtHome = false
        state.cursorMood = .focus
        if let label { state.cursorLabel = label }
        state.cursorPoint = p
        DispatchQueue.main.asyncAfter(deadline: .now() + time) { [self] in
            if click { state.clickPulse += 1 }
            state.cursorMood = .happy
            arrive()
            // Linger a beat where it acted, then glide back beside your mouse.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) { [self] in
                if flight == id && state.phase != .working && state.phase != .confirm { state.cursorGoHome() }
            }
        }
    }

    /// Holds and slides in a straight line (sliders).
    func drag(to p: CGPoint, duration: Double) {
        flight += 1
        let id = flight
        CompanionModel.shared.drag(to: p, duration: duration)
        state.cursorPoint = p
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.7) { [self] in
            if flight == id && state.phase != .working && state.phase != .confirm { state.cursorGoHome() }
        }
    }

    func home() { flight += 1; state.cursorGoHome() }
}

/// What each app calls things, so commands work app by app.
enum AppProfile {
    enum TabKeys { case cmdNumber, ctrlNumber, none }

    static let cmdNumberTabs: Set<String> = Browser.bundleIDs.union([
        "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.mitchellh.ghostty",
    ])
    static let ctrlNumberTabs: Set<String> = ["com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "com.exafunction.windsurf"]
    /// Apps where ⌘⇧] / ⌘⇧[ move between tabs.
    static let bracketTabs: Set<String> = cmdNumberTabs.union(ctrlNumberTabs).union(["com.apple.finder", "com.apple.dt.Xcode"])

    static var frontID: String { NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "" }

    static func tabKeys(_ id: String) -> TabKeys {
        if cmdNumberTabs.contains(id) { return .cmdNumber }
        if ctrlNumberTabs.contains(id) { return .ctrlNumber }
        return .none
    }
    static var frontHasTabs: Bool { bracketTabs.contains(frontID) }

    static let chatApps: Set<String> = [
        "net.whatsapp.WhatsApp", "desktop.WhatsApp", "com.apple.MobileSMS", "com.hnc.Discord", "com.tinyspeck.slackmacgap",
        "ru.keepcoder.Telegram", "com.microsoft.teams2", "com.facebook.archon", "org.whispersystems.signal-desktop",
    ]
}

/// Fast, time-boxed searches of the accessibility tree.
enum AXFind {
    /// A button in the front window's toolbar/tab strip (never inside web pages), e.g. "New Tab".
    static func toolbarButton(_ names: [String], budgetMs: Double = 70) -> CGRect? {
        guard AX.trusted, let pid = NSWorkspace.shared.frontmostApplication?.realPID,
              let win = AX.element(AX.app(pid), kAXFocusedWindowAttribute) else { return nil }
        let deadline = Date().addingTimeInterval(budgetMs / 1000)
        let wanted = names.map { $0.lowercased() }
        var queue: [AXUIElement] = [win]
        var seen = 0
        while !queue.isEmpty, Date() < deadline, seen < 600 {
            let el = queue.removeFirst(); seen += 1
            let role: String = AX.attr(el, kAXRoleAttribute) ?? ""
            if role == "AXWebArea" || role == "AXScrollArea" && seen > 40 { continue }
            if role == "AXButton" {
                for key in [kAXDescriptionAttribute, kAXTitleAttribute, kAXHelpAttribute] {
                    if let s: String = AX.attr(el, key), wanted.contains(where: { s.lowercased() == $0 || s.lowercased().hasPrefix($0) }),
                       let f = AX.frame(el), f.width > 4 { return f }
                }
            }
            queue.append(contentsOf: AX.children(el))
        }
        return nil
    }

    struct Tab { var element: AXUIElement; var frame: CGRect; var title: String; var selected: Bool }

    static func frontWindow() -> AXUIElement? {
        guard AX.trusted, let pid = NSWorkspace.shared.frontmostApplication?.realPID else { return nil }
        return AX.element(AX.app(pid), kAXFocusedWindowAttribute)
    }

    /// The tabs in a window's tab strip, left to right.
    static func tabs(in window: AXUIElement?, budgetMs: Double = 120) -> [Tab] {
        guard let window else { return [] }
        let deadline = Date().addingTimeInterval(budgetMs / 1000)
        var queue: [AXUIElement] = [window]
        var seen = 0
        while !queue.isEmpty, Date() < deadline, seen < 500 {
            let el = queue.removeFirst(); seen += 1
            let role: String = AX.attr(el, kAXRoleAttribute) ?? ""
            if role == "AXWebArea" { continue }
            if role == "AXTabGroup" {
                let tabs = AX.children(el).filter { ["AXRadioButton", "AXTab"].contains((AX.attr($0, kAXRoleAttribute) as String?) ?? "") }
                guard !tabs.isEmpty else { continue }
                return tabs.compactMap { t in
                    guard let f = AX.frame(t) else { return nil }
                    let titles = [kAXTitleAttribute, kAXDescriptionAttribute].compactMap { AX.attr(t, $0) as String? }
                    let on = (AX.attr(t, kAXValueAttribute) as NSNumber?)?.intValue == 1 || (AX.attr(t, kAXSelectedAttribute) as Bool?) == true
                    return Tab(element: t, frame: f, title: titles.first { !$0.isEmpty } ?? "", selected: on)
                }
            }
            queue.append(contentsOf: AX.children(el))
        }
        return []
    }

    /// The nth tab in the front window (0 = last).
    static func tab(_ n: Int) -> Tab? {
        let all = tabs(in: frontWindow())
        let i = n == 0 ? all.count - 1 : n - 1
        return all.indices.contains(i) ? all[i] : nil
    }

    /// A tab in the front window whose title contains this name ("reddit"). Prefers the one you're on.
    static func tabNamed(_ name: String) -> Tab? {
        let q = name.lowercased().replacingOccurrences(of: " ", with: "")
        guard !q.isEmpty else { return nil }
        let hits = tabs(in: frontWindow()).filter { $0.title.lowercased().replacingOccurrences(of: " ", with: "").contains(q) || IntentParser.tab($0.title, isSite: name.lowercased()) }
        return hits.first { $0.selected } ?? hits.first
    }

    /// An open tab showing this site, in any window of your browser: (browser, window, tab).
    static func openTab(site: String) -> (NSRunningApplication, AXUIElement, Tab)? {
        guard AX.trusted else { return nil }
        let defaultID = Browser.defaultBrowserURL.flatMap { Bundle(url: $0)?.bundleIdentifier }
        let front = NSWorkspace.shared.frontmostApplication
        let running = NSWorkspace.shared.runningApplications.filter { Browser.bundleIDs.contains($0.bundleIdentifier ?? "") }
        // The browser in front, else your default one.
        let app = running.first { $0.realPID == front?.realPID } ?? running.first { $0.bundleIdentifier == defaultID } ?? running.first
        guard let app else { return nil }
        let root = AX.app(app.realPID)
        var windows: [AXUIElement] = AX.element(root, kAXFocusedWindowAttribute).map { [$0] } ?? []
        windows += ((AX.attr(root, kAXWindowsAttribute) as [AXUIElement]?) ?? []).filter { w in !windows.contains { CFEqual($0, w) } }
        for w in windows.prefix(8) {
            let hits = tabs(in: w).filter { IntentParser.tab($0.title, isSite: site) }
            if let t = hits.first(where: { $0.selected }) ?? hits.first { return (app, w, t) }
        }
        return nil
    }

    /// Something on screen with this name, in the front app (buttons, links, rows, sidebar items, channels, web pages).
    /// Exact names win over partial ones. Time-boxed so it stays instant.
    static func named(_ name: String, budgetMs: Double = 300) -> (AXUIElement, CGRect, String)? {
        guard AX.trusted, let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let root = AX.app(app.realPID)
        if Browser.bundleIDs.contains(app.bundleIdentifier ?? "") || (app.bundleIdentifier ?? "").contains("Discord")
            || (app.bundleIdentifier ?? "").contains("slack") || (app.bundleIdentifier ?? "").contains("WhatsApp") {
            AX.enableWebAccessibility(app.realPID)
        }
        guard let win = AX.element(root, kAXFocusedWindowAttribute), let wf = AX.frame(win) else { return nil }
        let q = name.lowercased().trimmingCharacters(in: .whitespaces)
        let t0 = Date()
        var best: (AXUIElement, CGRect, String, Int)?
        func consider(_ el: AXUIElement, _ role: String, _ f: CGRect) {
            for key in [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute] {
                guard let raw: String = AX.attr(el, key) else { continue }
                let l = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                guard !l.isEmpty, l.count < 120 else { continue }
                var score = 0
                if l == q { score = 3 } else if l.hasPrefix(q + " ") || l.hasPrefix(q) && q.count >= 4 { score = 2 }
                else if q.count >= 4, l.range(of: "\\b" + NSRegularExpression.escapedPattern(for: q) + "\\b", options: .regularExpression) != nil { score = 1 }
                if score > 0, role != "AXTextField", role != "AXTextArea" {
                    if ["AXButton", "AXLink", "AXRow", "AXCell", "AXMenuItem"].contains(role) { score += 1 }
                    if best == nil || score > best!.3 { best = (el, f, role, score) }
                }
                return
            }
        }
        // Web pages first, by asking the page itself: walking a long feed takes far too long.
        for page in webAreas(in: win) {
            for el in AX.search(page, name) ?? [] {
                guard let f = AX.frame(el), f.width > 2, f.height > 2, wf.contains(f.center) else { continue }
                consider(el, AX.attr(el, kAXRoleAttribute) ?? "", f)
                if let b = best, b.3 >= 4 { return (b.0, b.1, b.2) }
            }
        }
        let deadline = t0.addingTimeInterval(budgetMs / 1000)
        var stack: [AXUIElement] = [win]
        var seen = 0
        let skip: Set<String> = ["AXScrollBar", "AXValueIndicator", "AXMenuBar"]
        while let el = stack.popLast(), Date() < deadline, seen < 6000 {
            seen += 1
            let role: String = AX.attr(el, kAXRoleAttribute) ?? ""
            if skip.contains(role) { continue }
            if let f = AX.frame(el), f.width > 2, f.height > 2, f.intersects(wf) {
                consider(el, role, f)
                if let b = best, b.3 >= 4 { return (b.0, b.1, b.2) }
            }
            stack.append(contentsOf: AX.children(el).reversed())
        }
        return best.map { ($0.0, $0.1, $0.2) }
    }

    /// The web pages showing in a window (Chrome, Safari, Discord, Slack…).
    static func webAreas(in window: AXUIElement, budgetMs: Double = 80) -> [AXUIElement] {
        let deadline = Date().addingTimeInterval(budgetMs / 1000)
        var queue = [window], out: [AXUIElement] = [], i = 0
        while i < queue.count, i < 400, Date() < deadline {
            let el = queue[i]; i += 1
            if (AX.attr(el, kAXRoleAttribute) as String?) == "AXWebArea" { out.append(el); continue }
            queue += AX.children(el)
        }
        return out
    }

    /// The app's icon in the Dock.
    static func dockIcon(for appName: String) -> CGRect? {
        guard AX.trusted, let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return nil }
        let root = AX.app(dock.realPID)
        let q = appName.lowercased()
        for list in AX.children(root) {
            for item in AX.children(list) {
                guard let t: String = AX.attr(item, kAXTitleAttribute) else { continue }
                let n = t.lowercased()
                if n == q || n.hasPrefix(q) || q.hasPrefix(n) { return AX.frame(item) }
            }
        }
        return nil
    }

    /// The message box of a chat: the focused text field, else the lowest wide editable field.
    static func chatInput(budgetMs: Double = 250) -> (AXUIElement, CGRect)? {
        guard AX.trusted, let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let root = AX.app(app.realPID)
        AX.enableWebAccessibility(app.realPID)
        let editable: Set<String> = ["AXTextArea", "AXTextField", "AXComboBox"]
        if let f = AX.element(root, kAXFocusedUIElementAttribute), let role: String = AX.attr(f, kAXRoleAttribute),
           editable.contains(role), (AX.attr(f, kAXSubroleAttribute) as String?) != "AXSecureTextField", let r = AX.frame(f) {
            return (f, r)
        }
        guard let win = AX.element(root, kAXFocusedWindowAttribute), let wf = AX.frame(win) else { return nil }
        let deadline = Date().addingTimeInterval(budgetMs / 1000)
        var best: (AXUIElement, CGRect)?
        var stack: [AXUIElement] = [win]
        var seen = 0
        while let el = stack.popLast(), Date() < deadline, seen < 5000 {
            seen += 1
            let role: String = AX.attr(el, kAXRoleAttribute) ?? ""
            if editable.contains(role), (AX.attr(el, kAXSubroleAttribute) as String?) != "AXSecureTextField",
               let r = AX.frame(el), r.width > wf.width * 0.25, r.maxY > wf.midY {
                if best == nil || r.maxY > best!.1.maxY { best = (el, r) }
                continue
            }
            stack.append(contentsOf: AX.children(el))
        }
        return best
    }

    /// Whether the front browser tab is empty (a fresh New Tab / Start Page).
    static func frontTabIsBlank() -> Bool {
        guard let pid = NSWorkspace.shared.frontmostApplication?.realPID,
              let win = AX.element(AX.app(pid), kAXFocusedWindowAttribute),
              let title: String = AX.attr(win, kAXTitleAttribute) else { return false }
        let t = title.lowercased()
        return t.isEmpty || t.hasPrefix("new tab") || t.hasPrefix("start page") || t.hasPrefix("untitled") || t == "favorites"
    }
}
