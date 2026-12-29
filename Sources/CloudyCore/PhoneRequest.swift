import CoreGraphics
import Foundation

/// Things you can say about your iPhone that need no AI.
public enum PhoneCommand: Equatable, Sendable {
    case show, home, switcher
    case open(String)
    case scroll(ScrollRequest)

    /// "on my iPhone", "go to my phone", "iPhone mirroring". Not "a case for my iPhone" or "I'm on the phone".
    public static func mentionsPhone(_ raw: String) -> Bool {
        let t = IntentParser.clean(raw)
        return IntentParser.matches(t, #"\b(on|in|inside|from|using|with|through|via) my (i ?phone|phone)\b|\bi ?phone mirroring\b|\b(go|switch|over|back|take me|connect|jump|move) to my (i ?phone|phone)\b|\b(open|open up|show|show me|unlock|control|use|mirror|operate|check|bring up|scroll|connect) my (i ?phone|phone)\b|\bmy (i ?phone|phone)'?s (home ?screen|screen|settings|app|apps)\b"#)
            && !IntentParser.matches(t, #"\b(on|in) my mac\b"#)
    }

    /// "On my iPhone, what's the battery at?" → "what's the battery at": what is asked, without where.
    public static func withoutPlace(_ raw: String) -> String {
        IntentParser.clean(raw).replacingOccurrences(of: #"^(on|in|inside|using|with) my (i ?phone|phone),? (?=\w)"#, with: "", options: .regularExpression)
    }

    /// The whole request, or nil when it needs the AI. `inFront`: the iPhone is what you're looking at, so "open Settings" means there.
    public static func parse(_ raw: String, inFront: Bool) -> PhoneCommand? {
        let t = IntentParser.clean(raw), named = mentionsPhone(raw)
        guard named || inFront, !IntentParser.matches(t, #"\b(on|in) my mac\b"#) else { return nil }
        // What's left once the phone itself is taken out: "open settings", "go home".
        var s = t.replacingOccurrences(of: #"^(go|switch|jump|move|go over|take me) to my (i ?phone|phone)( and( then)?|,)? (?=\w)"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #",? ?\b(on|in|inside|from|using|through|via) (my (i ?phone|phone)|(the )?i ?phone mirroring)( app)?$|^(on|in|using) my (i ?phone|phone),? "#, with: "", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " ,"))
        if named, s.isEmpty || IntentParser.matches(s, #"^((go|switch|over|back|take me|connect|jump|move|go back|go over) to|open|open up|show|show me|control|use|mirror|operate|bring up|connect|connect to|start|launch) (my )?(the )?(i ?phone|phone|i ?phone mirroring)( app)?$|^i ?phone mirroring$"#) { return .show }
        if IntentParser.matches(s, #"^(go |go back |back |take me |return |press |show )?(to )?(the |my )?(home|home ?screen|home button|i ?phone'?s home ?screen)$|^(close|exit|leave) (this|the|this app|the app|it)( app)?$"#) { return .home }
        if IntentParser.matches(s, #"^(open |show |show me )?(the |my )?(app switcher|recent apps|open apps)$"#) { return .switcher }
        if let r = IntentParser.parseScroll(s) { return .scroll(r) }
        guard let name = IntentParser.capture(s, #"^(?:open up|open|launch|start|go to|switch to|bring up|pull up) (?:the |my )?(.+?)(?: app| application)?$"#),
              name.split(separator: " ").count <= 3, !IntentParser.matches(name, #"\b(and|then|to|for|with|from|in|on|about|first|second|third|last|next|latest|this|that|it|tab|message|messages from|chat|post|photo|link|notification|notifications|story|profile)\b"#) else { return nil }
        return .open(name)
    }

    /// Meant for a browser or a Mac window. With the iPhone in front, the AI works out what it means there.
    public static func needsLook(_ i: Intent) -> Bool {
        switch i {
        case .newTab, .closeTab, .reopenTab, .nextTab, .previousTab, .goToTab, .back, .forward, .reload, .search, .find, .reply, .undo, .save, .selectAll, .copy, .openApp, .switchTo, .openURL: true
        default: false
        }
    }
}

/// What the iPhone Mirroring window is showing, going by the words in it.
public enum PhoneScreen: Equatable, Sendable {
    case ready
    case waiting
    /// A button that carries on, like Resume.
    case press(String)
    /// Only you can fix this.
    case needsYou(String)

    static let blocked: [(String, String)] = [
        ("iphone in use", "Lock your iPhone, then ask me again"), ("lock your iphone", "Lock your iPhone, then ask me again"),
        ("ended due to iphone use", "Lock your iPhone, then ask me again"), ("no longer in use", "Lock your iPhone, then ask me again"),
        ("unlock your iphone", "Unlock your iPhone once, then ask me again"), ("follow the instructions on", "Follow the steps on your iPhone, then ask me again"),
        ("mac login", "Use Touch ID or your Mac password for your iPhone, then ask me again"), ("mirroring is locked", "Use Touch ID or your Mac password for your iPhone, then ask me again"),
        ("iphone not found", "Bring your iPhone closer, with Wi‑Fi and Bluetooth on"), ("unable to connect to iphone", "Bring your iPhone closer, with Wi‑Fi and Bluetooth on"),
        ("is near your mac", "Bring your iPhone closer, with Wi‑Fi and Bluetooth on"), ("is near this mac", "Bring your iPhone closer, with Wi‑Fi and Bluetooth on"),
        ("welcome to iphone mirroring", "Set up iPhone Mirroring first: it only takes a minute"), ("iphone not enabled", "Set up iPhone Mirroring first: it only takes a minute"),
        ("not available in your country", "iPhone Mirroring isn't available in your region"), ("mirroring not supported", "This Mac can't use iPhone Mirroring"),
        ("mirroring restricted", "iPhone Mirroring is turned off by whoever manages this Mac"), ("icloud signed out", "Sign in to iCloud on this Mac first"),
    ]
    /// Short enough to appear on an ordinary Settings page, so the whole line has to match.
    static let titles = ["bluetooth off": "Turn on Bluetooth on this Mac", "wi-fi off": "Turn on Wi‑Fi on this Mac", "wlan off": "Turn on Wi‑Fi on this Mac", "update required": "Your iPhone needs an update first"]

    /// These screens hold a few lines only, so a busy page that mentions Bluetooth isn't mistaken for one.
    public static func of(_ lines: [String]) -> PhoneScreen {
        let l = lines.map { $0.lowercased().replacingOccurrences(of: "\u{a0}", with: " ").replacingOccurrences(of: "‑", with: "-").trimmingCharacters(in: .whitespacesAndNewlines) }
        guard l.count <= 14 else { return .ready }
        let all = l.joined(separator: " ")
        if all.contains("connection paused") || all.contains("connection interrupted") || all.contains("timed out"), !all.contains("in use"), !all.contains("lock your") {
            for b in ["resume", "try again", "connect"] where l.contains(b) { return .press(b) }
        }
        if let b = blocked.first(where: { all.contains($0.0) }) { return .needsYou(b.1) }
        if let t = l.compactMap({ titles[$0] }).first { return .needsYou(t) }
        if l.contains(where: { $0.hasPrefix("connecting to") || $0.hasPrefix("unlocking ") }) { return .waiting }
        return .ready
    }

    /// The search result for an app, not the search box where its name was just typed.
    /// The box sits at the very top or bottom of the screen.
    public static func result(_ name: String, in seen: [SeenText], screen: CGRect) -> SeenText? {
        let q = ScreenMatch.words(name)
        guard !q.isEmpty, screen.height > 0 else { return nil }
        let hits = seen.filter { t in
            let w = ScreenMatch.words(t.text), y = (t.frame.midY - screen.minY) / screen.height
            return (w == q || w.joined() == q.joined()) && y > 0.12 && y < 0.86
        }
        return hits.min { $0.frame.minY < $1.frame.minY }
    }

    /// Which way a list moved, in points (positive: its content went up). Nil if nothing can be compared.
    public static func shift(from a: [SeenText], to b: [SeenText]) -> CGFloat? {
        func once(_ s: [SeenText]) -> [String: CGFloat] {
            Dictionary(grouping: s.filter { $0.text.count >= 4 }, by: \.text).compactMapValues { $0.count == 1 ? $0[0].frame.midY : nil }
        }
        let x = once(a), y = once(b)
        let moved = x.compactMap { k, v in y[k].map { v - $0 } }.filter { abs($0) > 6 }.sorted()
        return moved.count >= 2 ? moved[moved.count / 2] : nil
    }
}
