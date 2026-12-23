import AppKit
import CloudyCore

/// Any app's menu bar (File, Edit, Object…). Works the same everywhere, including pro apps that describe nothing else.
enum Menus {
    private static func bar() -> [(String, AXUIElement)] {
        guard AX.trusted, let pid = AX.frontApp?.realPID, let bar = AX.element(AX.app(pid), kAXMenuBarAttribute) else { return [] }
        return AX.children(bar).compactMap { el in (AX.attr(el, kAXTitleAttribute) as String?).map { ($0, el) } }
    }

    static func titles() -> [String] { bar().map(\.0).filter { $0 != "Apple" && !$0.isEmpty } }

    private static func items(_ el: AXUIElement) -> [(String, AXUIElement)] {
        AX.children(el).filter { (AX.attr($0, kAXRoleAttribute) as String?) == "AXMenu" }.flatMap(AX.children)
            .compactMap { i in (AX.attr(i, kAXTitleAttribute) as String?).flatMap { $0.isEmpty ? nil : ($0, i) } }
    }

    enum Found { case item(AXUIElement, path: [String], top: CGRect?), missing(String) }

    /// ["File", "New…"], or just ["Export As"] to look through every menu.
    static func find(_ path: [String]) -> Found {
        let top = bar()
        guard let first = path.first, !top.isEmpty else { return .missing("This app has no menus I can use.") }
        if let i = MenuMatch.index(of: first, in: top.map(\.0)) {
            var el = top[i].1, walked = [top[i].0]
            for name in path.dropFirst() {
                let list = items(el)
                guard let j = MenuMatch.index(of: name, in: list.map(\.0)) else {
                    return .missing("No “\(name)” in \(walked.joined(separator: " > ")). It has: " + list.map(\.0).prefix(60).joined(separator: ", "))
                }
                el = list[j].1; walked.append(list[j].0)
            }
            let inside = items(el)
            if !inside.isEmpty { return .missing("\(walked.joined(separator: " > ")) is a menu. Choose one of: " + inside.map(\.0).prefix(60).joined(separator: ", ")) }
            return .item(el, path: walked, top: AX.frame(top[i].1))
        }
        // Only a name: search every menu, nearest levels first.
        let deadline = Date().addingTimeInterval(1.2)
        var level = top.filter { $0.0 != "Apple" }.map { ($0.1, [$0.0], AX.frame($0.1)) }
        for _ in 0..<3 {
            var next: [(AXUIElement, [String], CGRect?)] = []
            for (el, walked, r) in level where Date() < deadline {
                let list = items(el)
                if let j = MenuMatch.index(of: path.last!, in: list.map(\.0)), items(list[j].1).isEmpty { return .item(list[j].1, path: walked + [list[j].0], top: r) }
                next += list.map { ($0.1, walked + [$0.0], r) }
            }
            level = next
        }
        return .missing("No menu item “\(path.last!)”. Menus: " + titles().joined(separator: ", "))
    }

    static func enabled(_ el: AXUIElement) -> Bool { (AX.attr(el, kAXEnabledAttribute) as Bool?) ?? true }

    // MARK: Known commands

    /// Every command in the front app's menus, read quietly when you switch to it, so matching what you say takes no time.
    private static let lock = NSLock()
    nonisolated(unsafe) private static var index: [pid_t: (paths: [[String]], at: Date)] = [:]
    nonisolated(unsafe) private static var reading: Set<pid_t> = []

    static func match(_ request: String) -> [String]? {
        guard let pid = AX.frontApp?.realPID else { return nil }
        let known = lock.withLock { index[pid] }
        // Menus change ("Show Rulers" becomes "Hide Rulers"): keep them fresh for the next request.
        if known == nil || Date().timeIntervalSince(known!.at) > 60 { learn(pid) }
        return known.flatMap { SpokenMenu.match(request, in: $0.paths) }
    }

    /// For the test hook.
    static var known: [String] { AX.frontApp.flatMap { a in lock.withLock { index[a.realPID]?.paths } }?.map { $0.joined(separator: " > ") } ?? [] }

    static func learn(_ pid: pid_t? = nil, after delay: Double = 0) {
        guard AX.trusted, let pid = pid ?? AX.frontApp?.realPID, pid != ProcessInfo.processInfo.processIdentifier,
              lock.withLock({ reading.insert(pid).inserted }) else { return }
        Task.detached(priority: .utility) {
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            defer { lock.withLock { _ = reading.remove(pid) } }
            guard let bar = AX.element(AX.app(pid), kAXMenuBarAttribute) else { return }
            let t = Date(), deadline = t.addingTimeInterval(4)
            var out: [[String]] = []
            func walk(_ el: AXUIElement, _ path: [String]) {
                guard Date() < deadline, out.count < 3000 else { return }
                let inside = items(el)
                if inside.isEmpty { if path.count > 1 { out.append(path) }; return }
                guard path.count < 4 else { return }
                for (name, e) in inside.prefix(120) where !SpokenMenu.skipped.contains(name.lowercased()) { walk(e, path + [name]) }
            }
            for el in AX.children(bar) {
                guard let name = AX.attr(el, kAXTitleAttribute) as String?, !name.isEmpty, !SpokenMenu.skipped.contains(name.lowercased()) else { continue }
                walk(el, [name])
            }
            let first = lock.withLock { () -> Bool in
                let new = index[pid] == nil
                if !out.isEmpty { index[pid] = (out, Date()) }
                if index.count > 12, let old = index.min(by: { $0.value.at < $1.value.at }) { index[old.key] = nil }
                return new
            }
            if first { Log.write("menus: \(out.count) commands in \(NSRunningApplication(processIdentifier: pid)?.localizedName ?? "?"), \(Int(Date().timeIntervalSince(t) * 1000)) ms") }
        }
    }
}
