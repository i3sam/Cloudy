import Foundation

/// "to 40" or "a bit more".
public enum LevelChange: Equatable, Sendable { case set(Int), by(Int) }

extension IntentParser {
    /// "turn up the brightness", "dim the screen", "brightness to 50".
    static func brightness(_ t: String) -> Intent? {
        if matches(t, #"^((make (it|the screen|my screen) )?brighter|brighten( the| my)? (screen|display))$"#) { return .brightness(.by(15)) }
        if matches(t, #"^((make (it|the screen|my screen) )?(dimmer|darker)|dim( the| my| it)?( screen| display)?)$"#) { return .brightness(.by(-15)) }
        guard matches(t, #"\bbrightness\b"#), !matches(t, #"\bkeyboard\b"#) else { return nil }
        let asVolume = t.replacingOccurrences(of: #"\b(screen|display)('?s)?\b"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: "brightness", with: "volume")
        switch volume(asVolume.split(separator: " ").joined(separator: " ")) {
        case .setVolume(let v): return .brightness(.set(v))
        case .changeVolume(let v): return .brightness(.by(v))
        case .volumeUp: return .brightness(.by(15))
        case .volumeDown: return .brightness(.by(-15))
        default: return nil
        }
    }

    /// Right after "increase the volume", "put it to a hundred" and "a bit more" still mean the volume.
    public static func continuing(_ raw: String, after last: Intent) -> String {
        let noun: String, wasUp: Bool
        switch last {
        case .volumeUp: noun = "volume"; wasUp = true
        case .volumeDown: noun = "volume"; wasUp = false
        case .setVolume, .mute, .unmute: noun = "volume"; wasUp = true
        case .changeVolume(let v), .brightness(.by(let v)): noun = { if case .brightness = last { return "brightness" }; return "volume" }(); wasUp = v > 0
        case .brightness(.set): noun = "brightness"; wasUp = true
        default: return raw
        }
        let t = clean(raw).replacingOccurrences(of: #"( ?%| percent)$"#, with: "", options: .regularExpression)
        if let n = capture(t, #"^(?:(?:set|put|turn|make|change|bring|take|increase|raise|lower|decrease) )?(?:(?:it|that) )?(?:up |down )?(?:to |at )?([a-z0-9 ]+)$"#), percent(n) != nil {
            return "set the \(noun) to \(n)"
        }
        if matches(t, #"^((turn|bring|take|put) (it|that) )?(up|higher|louder|brighter)( more| a bit| a little)*$"#) { return "\(noun) up" }
        if matches(t, #"^((turn|bring|take|put) (it|that) )?(down|lower|quieter|dimmer)( more| a bit| a little)*$"#) { return "\(noun) down" }
        if matches(t, #"^(a (bit|little) )?more$|^more$|^keep going$"#) { return "\(noun) \(wasUp ? "up" : "down")" }
        return raw
    }

    // MARK: - Tabs that are already open

    /// The site's name in tab titles: "https://www.youtube.com" → "youtube". Only for home pages, not deep links.
    public static func siteName(forHome url: String) -> String? {
        guard let u = URL(string: url.contains("://") ? url : "https://" + url), let host = u.host?.lowercased(),
              u.path.isEmpty || u.path == "/", u.query == nil else { return nil }
        if let known = knownSites.filter({ URL(string: $0.value)?.host == host && $0.value.split(separator: "/").count <= 2 }).keys
            .filter({ !$0.contains(".") }).max(by: { ($0.count, $1) < ($1.count, $0) }) { return known == "twitter" ? "x" : known }
        let parts = host.split(separator: ".").map(String.init)
        return parts.count >= 2 ? parts[parts.count - 2] : nil
    }

    public static func properName(_ site: String) -> String {
        ["youtube": "YouTube", "github": "GitHub", "linkedin": "LinkedIn", "chatgpt": "ChatGPT", "tiktok": "TikTok", "whatsapp": "WhatsApp"][site] ?? site.capitalized
    }

    /// "Lofi beats - YouTube" is YouTube; "youtube - Google Search" isn't.
    public static func tab(_ title: String, isSite site: String) -> Bool {
        var t = title.lowercased()
        for s in [" - ", " | ", " — ", " – ", " • ", " · ", " / ", " : ", ": "] { t = t.replacingOccurrences(of: s, with: "\u{1}") }
        var parts = t.split(separator: "\u{1}").map { $0.trimmingCharacters(in: .whitespaces) }
        // What the browser adds after the page's own title.
        while let l = parts.last, parts.count > 1, l.hasPrefix("audio ") || l.hasPrefix("memory usage") || l.hasSuffix(" mb") || l.hasSuffix(" gb")
                || l.hasPrefix("part of group") || l == "google chrome" || l == "pinned" || l == "muted" { parts.removeLast() }
        guard !parts.contains("google search"), let first = parts.first, let last = parts.last else { return false }
        func bare(_ s: String) -> String { s.replacingOccurrences(of: #"^\(\d+\+?\)\s*"#, with: "", options: .regularExpression) }
        if bare(first) == site || bare(last) == site { return true }
        return site == "reddit" && (last.hasPrefix("r/") || last.hasPrefix("u/"))
    }

    // MARK: - Shortcuts, in plain words

    /// What a shortcut does, for the bar. Never "Pressed cmd+2".
    public static func plain(_ keys: String) -> String {
        let k = keys.lowercased().replacingOccurrences(of: "command", with: "cmd").replacingOccurrences(of: "control", with: "ctrl")
        if let i = shortcut(k) { return i.doneLabel }
        let names = ["cmd+l": "Address bar", "return": "Enter", "enter": "Enter", "esc": "Closed", "escape": "Closed", "tab": "Next field", "space": "Space",
                     "cmd+f": "Find", "cmd+c": "Copied", "cmd+v": "Pasted", "cmd+x": "Cut", "cmd+a": "Selected all", "cmd+z": "Undone", "cmd+shift+z": "Redone",
                     "cmd+s": "Saved", "cmd+n": "New window", "cmd+shift+w": "Closed window", "delete": "Deleted", "backspace": "Deleted",
                     "up": "Up", "down": "Down", "left": "Left", "right": "Right"]
        return names[k] ?? "Used a shortcut"
    }

    /// Browser shortcuts the AI likes, as the commands they are, so the cursor does them visibly.
    public static func shortcut(_ keys: String) -> Intent? {
        switch keys.lowercased() {
        case "cmd+t": return .newTab
        case "cmd+w": return .closeTab
        case "cmd+r": return .reload
        case "cmd+[": return .back
        case "cmd+]": return .forward
        case "cmd+shift+t": return .reopenTab
        case "cmd+shift+]", "ctrl+tab": return .nextTab
        case "cmd+shift+[", "ctrl+shift+tab": return .previousTab
        case "cmd+9": return .goToTab(0)
        case let k where k.count == 5 && k.hasPrefix("cmd+") && ("1"..."8").contains(String(k.last!)): return .goToTab(Int(String(k.last!))!)
        default: return nil
        }
    }
}
