import Foundation

/// One repeatable step the AI took that worked.
public enum SkillStep: Codable, Equatable, Sendable {
    case click(label: String, role: String)
    case keys(String)
    case menu([String])
    case url(String)
}

/// Things Cloudy has learned to do by itself: "open notifications" on Reddit → that button. Kept on this Mac.
/// Only short, harmless, repeatable things are learned; anything else goes to the AI every time.
public final class SkillStore: @unchecked Sendable {
    public struct Skill: Codable, Equatable, Sendable {
        public var place: String        // site or app
        public var request: String      // cleaned words
        public var steps: [SkillStep]
        public var uses = 0
    }
    private let url: URL
    private let lock = NSLock()
    private var skills: [Skill] = []

    public init(directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        url = directory.appendingPathComponent("skills.json")
        if let d = try? Data(contentsOf: url), let s = try? JSONDecoder().decode([Skill].self, from: d) { skills = s.filter { Playback.asked($0.request).isEmpty } }
    }

    public var all: [Skill] { lock.withLock { skills } }

    static func words(_ request: String) -> [String] {
        ScreenMatch.words(IntentParser.clean(request)).filter { !["the", "my", "a", "an", "on", "here", "up"].contains($0) }
    }
    static func key(_ request: String) -> String { words(request).joined(separator: " ") }

    /// Cheap check before looking up where the user is.
    public func knows(_ request: String) -> Bool { let k = Self.key(request); return lock.withLock { skills.contains { $0.request == k } } }

    public func find(_ request: String, place: String) -> Skill? {
        let k = Self.key(request)
        return lock.withLock { skills.first { $0.request == k && $0.place == place } }
    }

    /// Words that point at something different each time.
    static let changing: Set<String> = ["first", "second", "third", "fourth", "fifth", "last", "next", "previous", "this", "that", "it", "one", "two", "three",
                                        "new", "latest", "newest", "top", "random", "another", "other", "again", "same", "him", "her", "them", "today", "his"]
    static let verbs: Set<String> = ["open", "click", "press", "tap", "go", "to", "show", "hit", "select", "choose", "close", "turn", "off", "in", "of", "and", "button", "page", "start", "me"]

    /// Learnable = short, no typing, and the target is named by the request itself, so it means the same thing next time.
    public static func canLearn(_ request: String, _ steps: [SkillStep]) -> Bool {
        let w = words(request)
        guard (1...6).contains(w.count), (1...3).contains(steps.count), !w.contains(where: { changing.contains($0) || Int($0) != nil }) else { return false }
        // Playing or pausing depends on what is playing right now, and opening the page isn't playing it.
        guard Playback.asked(request).isEmpty else { return false }
        let topic = w.filter { !verbs.contains($0) }.map(stem)
        guard !topic.isEmpty else { return false }
        var named = 0, keysOnly = true
        for s in steps {
            let said: [String]
            switch s {
            case .click(let label, _):
                guard !label.isEmpty, label.count <= 40, !label.contains(where: \.isNumber), Safety.checkClick(label: label, role: nil) == .allow else { return false }
                said = ScreenMatch.words(label)
            case .menu(let path):
                guard let l = path.last, Safety.checkClick(label: l, role: nil) == .allow else { return false }
                said = path.flatMap(ScreenMatch.words)
            case .url(let u): said = ScreenMatch.words(u)
            case .keys(let k):
                // A bare key can type or send; only shortcuts are repeatable.
                guard k.contains("+"), !k.lowercased().contains("return"), !k.lowercased().contains("enter"), Safety.checkKeys(k, appName: nil) == .allow,
                      !["cmd+q", "cmd+w", "cmd+v", "cmd+x"].contains(k.lowercased()) else { return false }
                continue
            }
            keysOnly = false
            // Every place it went must be one you named: a detour or a wrong first try isn't worth repeating.
            if said.map(stem).contains(where: topic.contains) { named += 1 } else { return false }
        }
        return !keysOnly && named > 0
    }

    static func stem(_ w: String) -> String {
        for s in ["ing", "es", "s"] where w.count > s.count + 3 && w.hasSuffix(s) { return String(w.dropLast(s.count)) }
        return w
    }

    @discardableResult
    public func learn(_ request: String, place: String, steps: [SkillStep]) -> Bool {
        guard !place.isEmpty, Self.canLearn(request, steps) else { return false }
        let k = Self.key(request)
        lock.withLock {
            skills.removeAll { $0.request == k && $0.place == place }
            skills.insert(Skill(place: place, request: k, steps: steps), at: 0)
            if skills.count > 300 { skills.removeLast(skills.count - 300) }
        }
        save(); return true
    }

    public func used(_ s: Skill) {
        lock.withLock { if let i = skills.firstIndex(where: { $0.request == s.request && $0.place == s.place }) { skills[i].uses += 1 } }
        save()
    }
    public func forget(_ s: Skill) {
        lock.withLock { skills.removeAll { $0.request == s.request && $0.place == s.place } }
        save()
    }
    public func forgetAll() { lock.withLock { skills = [] }; save() }

    /// "reddit.com" for a page, the app's name otherwise.
    public static func place(app: String, url: String?) -> String {
        guard let host = url.flatMap(URL.init(string:))?.host?.lowercased() else { return app.lowercased() }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    private func save() {
        let s = lock.withLock { skills }
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted]
        if let d = try? e.encode(s) { try? d.write(to: url, options: .atomic) }
    }
}

extension IntentParser {
    static let screenVerbs = "(click|double click|right click|press|tap|hit|select|choose|pick|drag|draw|sketch|zoom|scroll|type|hover)"
    static let makeVerbs = "(open|close|create|make|add|insert|delete|duplicate|resize|rotate|move|export|save|rename|group|align|crop|show|hide|start|use|change|set)"
    static let screenNouns = "(button|canvas|artboard|document|file|folder|tab|window|menu|page|layer|panel|toolbar|tool|sidebar|icon|link|rectangle|square|circle|ellipse|shape|line|text|box|field|dialog|settings|preferences|notifications?|messages?|inbox|profile|feed|post|comments?|channel|server|chat|video|playlist|search|colou?r|font|image|picture|photo|project|slide|sheet|cell|column|row|screen)"

    /// Unmistakably for a computer ("click create new", "make a new canvas"), so it needs no “Cloudy” at any time.
    public static func isScreenCommand(_ raw: String) -> Bool {
        let t = clean(raw)
        let n = t.split(separator: " ").count
        guard (2...16).contains(n) else { return false }
        if matches(t, "^\(screenVerbs) ") { return n <= 10 || matches(t, "\\b\(screenNouns)\\b") }
        if t.hasPrefix("close to ") || t.hasPrefix("open to ") { return false }
        return matches(t, "^\(makeVerbs) .*\\b\(screenNouns)\\b")
    }
}
