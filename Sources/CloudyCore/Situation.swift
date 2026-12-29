import Foundation

/// What's already open and playing, so a task starts from there instead of from nothing.
public struct OpenTab: Equatable, Sendable {
    public var browser: String, title: String
    /// The tab you'd see if you went to that window.
    public var showing: Bool
    public var sound: Bool

    public init(browser: String, title raw: String, showing: Bool = false) {
        self.browser = browser; self.showing = showing
        // Chrome adds its own notes to a tab's title: “Song - Audio playing - Memory usage - 212 MB”.
        var t = raw; sound = false
        if let r = t.range(of: #"\s[-–—]\s(High m|M)emory usage\b.*$"#, options: [.regularExpression, .caseInsensitive]) { t.removeSubrange(r) }
        if let r = t.range(of: #"\s[-–—]\s(Audio|Video) playing\b.*$"#, options: [.regularExpression, .caseInsensitive]) { t.removeSubrange(r); sound = true }
        title = t.trimmingCharacters(in: .whitespaces)
    }
}

public enum Situation {
    /// For the AI. Short: every word here is read before every task.
    public static func text(front: String, apps: [String], tabs: [OpenTab], playing: [String], short: Bool = false) -> String {
        var lines: [String] = []
        let others = apps.filter { $0 != front }
        if !short, !others.isEmpty { lines.append("Also open: " + others.prefix(20).joined(separator: ", ")) }
        for (browser, all) in Dictionary(grouping: tabs, by: \.browser).sorted(by: { $0.key < $1.key }) {
            // The ones making sound matter most and must never be the ones left out.
            let kept = all.count <= (short ? 8 : 25) ? all : Array((all.filter { $0.sound || $0.showing } + all.filter { !$0.sound && !$0.showing }).prefix(short ? 8 : 25))
            lines.append("Tabs open in \(browser): " + kept.map { t in
                "“\(t.title.prefix(short ? 32 : 60))”" + (t.showing ? " (showing)" : "") + (t.sound ? " (playing sound)" : "")
            }.joined(separator: "; ") + (all.count > kept.count ? "; and \(all.count - kept.count) more" : ""))
        }
        if !playing.isEmpty { lines.append("Playing sound right now: " + playing.joined(separator: ", ")) }
        return lines.joined(separator: "\n")
    }

    /// The open tab someone means. One that's making sound wins a draw.
    public static func tab(_ name: String, in tabs: [OpenTab]) -> Int? {
        let order = tabs.indices.sorted { (tabs[$0].sound ? 0 : tabs[$0].showing ? 1 : 2, $0) < (tabs[$1].sound ? 0 : tabs[$1].showing ? 1 : 2, $1) }
        return NameMatch.best(name, in: order.map { ("tab", tabs[$0].title) }).map { order[$0] }
    }
}

/// Play and pause are often one button that swaps its name. Pressing it blindly stops what just started by itself.
public enum Playback {
    /// Whether a control says it would play or pause: “Pause (k)”, “Play”, but not “Play Blinding Lights”.
    public static func meaning(_ label: String) -> Bool? {
        var t = label.lowercased()
        t = t.replacingOccurrences(of: #"\(.*?\)|keyboard shortcut.*$"#, with: "", options: .regularExpression)
        let w = ScreenMatch.words(t).filter { !["the", "video", "song", "music", "track", "audio", "button"].contains($0) }
        switch w {
        case ["play"], ["resume"]: return true
        case ["pause"]: return false
        default: return nil
        }
    }

    public enum Move: Equatable, Sendable { case already, press(Int), notFound }

    /// `y`: how far down the screen it is. The player's own button sits lowest; a playlist's is above it.
    public static func move(play: Bool, _ items: [(role: String, label: String, y: Double)]) -> Move {
        var plays: Int?, pauses: Int?
        for (i, e) in items.enumerated() where ["button", "checkbox", "switch", "menuitem"].contains(e.role) {
            guard let says = meaning(e.label) else { continue }
            if says { if plays == nil || e.y > items[plays!].y { plays = i } } else if pauses == nil || e.y > items[pauses!].y { pauses = i }
        }
        if play { return pauses != nil ? .already : plays.map(Move.press) ?? .notFound }
        return pauses.map(Move.press) ?? (plays != nil ? .already : .notFound)
    }

    /// What the request wants: true to play, false to pause, both for “pause this and play that”. “Done” needs proof of each.
    public static func asked(_ request: String) -> Set<Bool> {
        func has(_ words: String) -> Bool { request.range(of: #"\b("# + words + #")\b(?!\s+(store|station|ground))"#, options: [.regularExpression, .caseInsensitive]) != nil }
        return Set((has("play|resume|unpause") ? [true] : []) + (has("pause") ? [false] : []))
    }
    /// “The cheapest one”, “the latest video”: only the results themselves can say which that is.
    public static func mustRead(_ request: String) -> Bool {
        request.range(of: #"\b(cheapest|lowest|highest|newest|latest|oldest|shortest|longest|nearest|closest|biggest|largest|smallest|fastest|best|top[- ]rated|most \w+|least \w+)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }
    /// Keys that flip play and pause without saying which.
    public static func isToggle(_ keys: String) -> Bool { ["space", "k", "playpause", "play", "spacebar"].contains(keys.lowercased()) }
}
