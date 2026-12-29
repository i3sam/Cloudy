import AppKit
import CloudyCore

/// Knows every installed app by name, so "open spotify" is instant.
final class AppIndex: @unchecked Sendable {
    static let shared = AppIndex()
    private var apps: [String: URL] = [:]
    private let lock = NSLock()

    static let aliases: [String: String] = [
        "chrome": "google chrome", "google": "google chrome", "vs code": "visual studio code", "vscode": "visual studio code",
        "code": "visual studio code", "settings": "system settings", "system preferences": "system settings",
        "preferences": "system settings", "word": "microsoft word", "excel": "microsoft excel", "powerpoint": "microsoft powerpoint",
        "outlook": "microsoft outlook", "teams": "microsoft teams", "edge": "microsoft edge", "brave": "brave browser",
        "arc": "arc", "files": "finder", "file explorer": "finder", "app store": "app store", "terminal": "terminal",
        "itunes": "music", "apple music": "music", "facetime": "facetime", "messages": "messages", "imessage": "messages",
        "text edit": "textedit", "calculator": "calculator", "calendar": "calendar", "notes": "notes", "photos": "photos",
        "mail": "mail", "maps": "maps", "reminders": "reminders", "activity monitor": "activity monitor", "whatsapp": "whatsapp",
        "chat gpt": "chatgpt", "codex": "codex",
    ]

    func refresh() {
        let fm = FileManager.default
        var dirs = ["/Applications", "/System/Applications", "/System/Applications/Utilities", "/Applications/Utilities",
                    "/System/Library/CoreServices"]
        dirs.append(fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path)
        var found: [String: URL] = [:]
        for dir in dirs {
            guard let items = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for item in items where item.hasSuffix(".app") {
                let name = String(item.dropLast(4)).lowercased()
                if found[name] == nil { found[name] = URL(fileURLWithPath: dir).appendingPathComponent(item) }
            }
            // One level of subfolders (e.g. /Applications/Adobe Photoshop 2026/…)
            for item in items where !item.hasSuffix(".app") {
                let sub = (dir as NSString).appendingPathComponent(item)
                guard let inner = try? fm.contentsOfDirectory(atPath: sub) else { continue }
                for app in inner where app.hasSuffix(".app") {
                    let name = String(app.dropLast(4)).lowercased()
                    if found[name] == nil { found[name] = URL(fileURLWithPath: sub).appendingPathComponent(app) }
                }
            }
        }
        lock.withLock { apps = found }
    }

    /// Exact name or alias only (no guessing).
    func findExact(_ spoken: String) -> URL? {
        var q = spoken.lowercased().trimmingCharacters(in: .whitespaces)
        for suffix in [" app", " application"] where q.hasSuffix(suffix) { q = String(q.dropLast(suffix.count)) }
        if let a = Self.aliases[q] { q = a }
        let all = lock.withLock { apps }
        if let u = all[q] { return u }
        let squashed = q.replacingOccurrences(of: " ", with: "")
        return all.first(where: { $0.key.replacingOccurrences(of: " ", with: "") == squashed })?.value
    }

    func find(_ spoken: String) -> URL? {
        var q = spoken.lowercased().trimmingCharacters(in: .whitespaces)
        for suffix in [" app", " application"] where q.hasSuffix(suffix) { q = String(q.dropLast(suffix.count)) }
        if let a = Self.aliases[q] { q = a }
        let all = lock.withLock { apps }
        if let u = all[q] { return u }
        let squashed = q.replacingOccurrences(of: " ", with: "")
        if let hit = all.first(where: { $0.key.replacingOccurrences(of: " ", with: "") == squashed }) { return hit.value }
        if q.count >= 4, let hit = all.filter({ $0.key.hasPrefix(q) }).min(by: { $0.key.count < $1.key.count }) { return hit.value }
        if q.count >= 5, let hit = all.filter({ $0.key.contains(q) }).min(by: { $0.key.count < $1.key.count }) { return hit.value }
        return nil
    }

    func running(_ spoken: String) -> NSRunningApplication? {
        let q = (Self.aliases[spoken.lowercased()] ?? spoken.lowercased())
        return NSWorkspace.shared.runningApplications.first {
            guard $0.activationPolicy == .regular, let n = $0.localizedName?.lowercased() else { return false }
            return n == q || n.hasPrefix(q) || n.replacingOccurrences(of: " ", with: "") == q.replacingOccurrences(of: " ", with: "")
        }
    }
}

enum Browser {
    static let bundleIDs: Set<String> = [
        "com.apple.Safari", "com.google.Chrome", "company.thebrowser.Browser", "com.microsoft.edgemac", "com.brave.Browser",
        "org.mozilla.firefox", "com.operasoftware.Opera", "com.vivaldi.Vivaldi", "company.thebrowser.dia", "com.google.Chrome.canary",
        "com.apple.SafariTechnologyPreview", "app.zen-browser.zen", "com.openai.atlas",
    ]

    static var frontmostIsBrowser: Bool {
        guard let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier else { return false }
        return bundleIDs.contains(id)
    }

    static var defaultBrowserURL: URL? {
        NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!)
    }

    /// Brings a browser to the front: the frontmost one, else a running one, else the default.
    static func activate(completion: @escaping (Bool) -> Void) {
        if frontmostIsBrowser { completion(true); return }
        let defaultID = defaultBrowserURL.flatMap { Bundle(url: $0)?.bundleIdentifier }
        let running = NSWorkspace.shared.runningApplications.filter { bundleIDs.contains($0.bundleIdentifier ?? "") }
        if let app = running.first(where: { $0.bundleIdentifier == defaultID }) ?? running.first {
            AppSwitcher.bringToFront(app)
            waitUntilFront(app.realPID, completion: completion)
            return
        }
        guard let url = defaultBrowserURL else { completion(false); return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init()) { app, _ in
            DispatchQueue.main.async {
                guard let app else { completion(false); return }
                waitUntilFront(app.realPID, completion: completion)
            }
        }
    }

    static func waitUntilFront(_ pid: pid_t, tries: Int = 40, completion: @escaping (Bool) -> Void) {
        if NSWorkspace.shared.frontmostApplication?.realPID == pid { completion(true); return }
        if tries == 0 { completion(false); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.025) { waitUntilFront(pid, tries: tries - 1, completion: completion) }
    }
}

/// When Cloudy's own window is in front, a command is still meant for the app you were using.
@MainActor
enum StepAside {
    private static var last: NSRunningApplication?

    static func saw(_ app: NSRunningApplication?) {
        if let app, app.processIdentifier != getpid(), app.activationPolicy == .regular { last = app }
    }

    static var needed: Bool { NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() }

    /// Goes back to that app, and waits until it's really in front (at most a second).
    static func go() async {
        guard needed else { return }
        let app = last.flatMap { $0.isTerminated ? nil : $0 } ?? NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first
        guard let app else { return }
        NSApp.yieldActivation(to: app)
        app.activate(from: .current)
        for _ in 0..<40 where needed { try? await Task.sleep(for: .milliseconds(25)) }
        Log.write("stepped aside for \(app.localizedName ?? "?")" + (needed ? ": didn't work" : ""))
    }
}

enum SystemControl {
    @discardableResult
    static func appleScript(_ source: String) -> String? {
        var err: NSDictionary?
        let out = NSAppleScript(source: source)?.executeAndReturnError(&err)
        if let err { NSLog("Cloudy AppleScript error: \(err)") ; return nil }
        return out?.stringValue ?? ""
    }

    static func setDarkMode(_ on: Bool) -> Bool {
        appleScript("tell application \"System Events\" to tell appearance preferences to set dark mode to \(on)") != nil
    }

    /// Sets the volume (and unmutes). Returns what it really is afterwards, or nil if this output has no volume control.
    @discardableResult
    static func setVolume(_ percent: Int) -> Int? {
        let p = max(0, min(100, percent))
        _ = appleScript("set volume output volume \(p)")
        if p > 0 { _ = appleScript("set volume output muted false") }
        return volume()
    }

    static func volume() -> Int? { appleScript("(output volume of (get volume settings)) as text").flatMap { Int($0) } }

    static func setMuted(_ muted: Bool) {
        appleScript("set volume output muted \(muted)")
    }

    static func screenshot() -> URL {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Desktop/Screenshot \(f.string(from: Date())).png")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", url.path]
        try? p.run()
        return url
    }

    static func open(_ path: String, args: [String] = []) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = [path] + args
        try? p.run()
    }
}

/// Bringing another app to the front from a background app.
/// `NSRunningApplication.activate` is silently ignored for background apps on recent macOS,
/// so we ask Launch Services to open it (which always activates), then double-check.
enum AppSwitcher {
    static func bringToFront(_ app: NSRunningApplication, done: ((Bool) -> Void)? = nil) {
        guard let url = app.bundleURL else {
            app.activate(options: [.activateAllWindows]); done?(true); return
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        config.addsToRecentItems = false
        NSWorkspace.shared.openApplication(at: url, configuration: config) { _, _ in
            DispatchQueue.main.async {
                app.activate(options: [.activateAllWindows])
                Browser.waitUntilFront(app.realPID, tries: 40) { ok in done?(ok) }
            }
        }
    }
}
