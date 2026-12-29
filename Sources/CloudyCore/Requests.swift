import Foundation

/// Quick facts answered on screen without the AI.
public enum Info: Equatable, Sendable {
    case time, date, battery
    /// nil = where you are.
    case weather(String?)
}

extension IntentParser {
    // MARK: - Volume, however it's phrased

    static let volumeWords: [String: Int] = ["zero": 0, "ten": 10, "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60,
                                             "seventy": 70, "eighty": 80, "ninety": 90, "hundred": 100, "half": 50, "max": 100,
                                             "maximum": 100, "full": 100, "highest": 100, "minimum": 0, "lowest": 0]

    static func percent(_ s: String) -> Int? {
        if let n = Int(s) { return min(100, max(0, n)) }
        var total: Int?
        for w in s.split(separator: " ").map(String.init) where !["a", "one"].contains(w) || s == w {
            guard let v = volumeWords[w] ?? number(w) else { return nil }
            total = (total ?? 0) + v
        }
        if s == "a" { return nil }
        return total.map { min(100, $0) }
    }

    /// "increase my laptop's volume", "put my MacBook volume to hundred", "turn it down a bit", "max volume".
    static func volume(_ t: String) -> Intent? {
        if matches(t, #"^(louder|turn (it|this|that) up( a (bit|little))?|make it louder)$"#) { return .volumeUp }
        if matches(t, #"^(quieter|softer|turn (it|this|that) down( a (bit|little))?|make it (quieter|softer))$"#) { return .volumeDown }
        var v = t.replacingOccurrences(of: #"\b(my|the|this|of|on|laptop|macbook|mac|computer|system|pro|air)('?s)?\b"#, with: " ", options: .regularExpression)
        v = v.replacingOccurrences(of: #"\bsound\b"#, with: "volume", options: .regularExpression)
        v = v.replacingOccurrences(of: "%", with: " ").replacingOccurrences(of: #"\b(percent|level)\b"#, with: " ", options: .regularExpression)
        v = v.split(separator: " ").joined(separator: " ")
        guard matches(v, #"\bvolume\b"#) else { return nil }
        let up = "(?:increase|raise|turn up|crank up|bring up|boost|up)", down = "(?:decrease|lower|reduce|turn down|bring down|drop)"
        if let n = capture(v, "^\(up) volume by ([a-z0-9 ]+)$") ?? capture(v, "^(?:turn )?volume up by ([a-z0-9 ]+)$"), let p = percent(n) { return .changeVolume(p) }
        if let n = capture(v, "^\(down) volume by ([a-z0-9 ]+)$") ?? capture(v, "^(?:turn )?volume down by ([a-z0-9 ]+)$"), let p = percent(n) { return .changeVolume(-p) }
        if let n = capture(v, #"^(?:set|put|turn|make|change|bring|increase|raise|decrease|lower|reduce)? ?(?:up |down )?volume (?:up |down )?(?:to |at )?([a-z0-9 ]+)$"#),
           let p = percent(n) { return .setVolume(p) }
        if matches(v, #"^(max|maximum|full) volume$|^volume all way up$|^(turn |put )?volume (to )?(max|maximum|full)$"#) { return .setVolume(100) }
        let bit = "( a bit| a little| more| a lot)?$"
        if matches(v, "^\(up) volume( up)?" + bit) || matches(v, "^(turn |put )?volume up" + bit) { return .volumeUp }
        if matches(v, "^\(down) volume( down)?" + bit) || matches(v, "^(turn |put )?volume down" + bit) { return .volumeDown }
        return nil
    }

    // MARK: - Quick facts

    static func info(_ t: String) -> Intent? {
        let what = "(what's|whats|what is|tell me|show me|check)"
        if matches(t, "^\(what) the (current )?time( right now| is it)?$|^what time is it( right now)?$") { return .info(.time) }
        if matches(t, "^\(what) (the|today's) date( today)?$|^what (day|date) is (it|today)( today)?$|^what's today$") { return .info(.date) }
        if matches(t, "^how much battery( do i have| is left| left)*$|^(\(what) )?(my |the )?battery( level| percentage| life)?$") { return .info(.battery) }
        let day = "( like)?( today| right now| outside| currently)?"
        if let city = capture(t, "^(?:what's|whats|what is|how's|how is|tell me|show me|check) the weather\(day) (?:in|for|at) (.+)$".replacingOccurrences(of: "( like)?( today|", with: "(?: like)?(?: today|")) {
            return .info(.weather(city.replacingOccurrences(of: #"( today| right now| now)$"#, with: "", options: .regularExpression)))
        }
        if matches(t, "^(what's|whats|what is|how's|how is|tell me|show me|check) the weather\(day)$") { return .info(.weather(nil)) }
        return nil
    }

    // MARK: - Is this meant for us?

    static let requestStarts: Set<String> = [
        "open", "close", "go", "click", "press", "tap", "hit", "select", "choose", "pick", "scroll", "type", "write", "send", "paste", "copy", "cut",
        "delete", "remove", "clear", "reply", "respond", "answer", "message", "text", "email", "search", "find", "look", "show", "play", "pause",
        "stop", "resume", "skip", "turn", "set", "put", "make", "change", "increase", "decrease", "raise", "lower", "add", "create", "start", "quit",
        "switch", "move", "drag", "save", "download", "upload", "share", "like", "follow", "read", "summarize", "summarise", "explain", "translate",
        "check", "tell", "give", "help", "leave", "return", "take", "use", "fill", "enter", "submit", "post", "book", "remind", "zoom", "mute", "unmute",
        "sort", "filter", "rename", "draft", "compose", "edit", "fix", "bring", "draw", "undo", "redo", "refresh", "reload", "join", "call",
        "what", "what's", "whats", "who", "who's", "where", "where's", "when", "why", "how", "how's", "which", "is", "are", "does", "do", "did",
    ]

    /// Without saying “Cloudy”, only something that sounds like a request counts. Talk in the room doesn't.
    public static func looksLikeRequest(_ raw: String) -> Bool {
        let t = clean(raw)
        let words = t.split(separator: " ").map(String.init)
        guard (2...22).contains(words.count), let first = words.first else { return false }
        return requestStarts.contains(first)
    }

    /// A request heard at any time, with no name in front. Leaves out the everyday things people say to each other
    /// that happen to start like a request ("what are you doing", "give me a second").
    public static func isRequest(_ raw: String) -> Bool {
        guard looksLikeRequest(raw) else { return false }
        let t = clean(raw)
        if matches(t, #"^(what|what's|whats|who|who's|where|where's|when|why|how|how's|which|is|are|does|do|did)\b.*\b(you|you're|your|we|we're)\b"#),
           !matches(t, #"^how (do|can|would) (you|we) "#) { return false }
        if matches(t, #"^like (i|you|we|he|she|they|it|it's|that|a|really|literally)\b"#) { return false }
        if matches(t, #"^(call|text|message|email|tell|give|leave|help|follow|take|join|answer) (me|us) (a (second|sec|minute|moment|break|call)|when|later|back|alone|tomorrow|tonight|if|after)\b"#) { return false }
        if matches(t, #"^(take care|look at (him|her|you|them|us)|stop (it|that|being|doing)|go (home|away|ahead|to (sleep|bed|school|work))|tell (him|her|them)|give (him|her|them)|help (him|her|them)|is (he|she)|are they|did (he|she|they)|does (he|she))\b"#) { return false }
        return true
    }

    /// The sentence sounds complete, so there's no need to wait long for more.
    public static func soundsFinished(_ raw: String) -> Bool {
        let words = clean(raw).split(separator: " ").map(String.init)
        guard words.count >= 3, looksLikeRequest(raw), !soundsUnfinished(raw), let last = words.last else { return false }
        return !danglingEnds.contains(last) && !["that", "saying", "called", "named", "is", "in", "on", "or", "but", "because", "from", "about", "then"].contains(last)
    }

    /// "go to tab…", "open a new…": the rest is still on its way, so give it a moment longer.
    public static func soundsUnfinished(_ raw: String) -> Bool {
        let t = clean(raw)
        guard t.contains(" "), let last = t.split(separator: " ").last.map(String.init) else { return false }
        return danglingEnds.contains(last) || ["new", "from", "about", "saying", "called", "named", "or", "but", "because"].contains(last)
            || matches(t, #"^(go|switch|jump) to (the )?tab( number)?$"#)
    }

    /// "It's nice. Open YouTube" → "Open YouTube", unless the earlier part was a request too.
    static func lastSentence(_ raw: String) -> String? {
        let parts = raw.replacingOccurrences(of: #"([.?!])\s+"#, with: "$1\n", options: .regularExpression)
            .split(separator: "\n").map(String.init)
        guard parts.count > 1, let last = parts.last, !parts.dropLast().contains(where: { looksLikeRequest($0) || parseOne(clean($0), original: $0) != nil }) else { return nil }
        // At the end of a longer conversation, a word like "cut" isn't a command, unless Cloudy is called by name.
        guard Wake.split(last).woke || parts.dropLast().reduce(0, { $0 + $1.split(separator: " ").count }) <= 4 else { return nil }
        return last
    }
}

/// "Hey Cloudy, …" detection.
public enum Wake {
    static let pattern = try! NSRegularExpression(
        pattern: #"^\s*(?:hey|hi|ok|okay|yo)?[\s,]*(?:cloudive|cl[ao]ude? ?(?:dive|if)|cloudd?(?:y|ie|i| e)|claud(?:e|y|ie)|clowdy|klaudie|clawed)\b[\s,.!?:]*"#,
        options: [.caseInsensitive])

    public static func split(_ s: String) -> (woke: Bool, rest: String) {
        let ns = s as NSString
        if let m = pattern.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)), m.range.length > 0 {
            return (true, ns.substring(from: m.range.length).trimmingCharacters(in: .whitespaces))
        }
        return (false, s)
    }
}
