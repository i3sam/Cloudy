import Foundation

/// "Open Chrome, go to YouTube, then uhh search for that Honda Civic video and play it, I guess": one clear request, however it's said.
/// Understood here, so it takes a second or two instead of an AI looking at ten screens.
public enum VideoRequest {
    private static let browser = #"(google chrome|chrome|safari|arc|firefox|brave|edge|browser)"#
    private static let actions = "open|go|search|find|look|click|press|type|write|send|reply|copy|paste|add|make|create|save|read|tell|summari[sz]e|compare|close|turn|set|change|put|share|like|subscribe|scroll|skip|pause|play|download"

    /// `onYouTube`: YouTube is already in front, so it needn't be named.
    public static func parse(_ raw: String, onYouTube: Bool = false) -> [Intent]? {
        var t = " " + IntentParser.clean(raw) + " "
        func sub(_ p: String, _ with: String) { t = t.replacingOccurrences(of: p, with: with, options: .regularExpression) }
        /// Takes `p` off the front. Returns its first group ("" if it has none), or nil if it isn't there.
        func take(_ p: String) -> String? {
            guard let re = try? NSRegularExpression(pattern: "^" + p), let m = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)), let all = Range(m.range, in: t) else { return nil }
            let g = m.numberOfRanges > 1 ? Range(m.range(at: 1), in: t).map { String(t[$0]) } ?? "" : ""
            t = t[all.upperBound...].trimmingCharacters(in: .whitespaces)
            return g
        }
        // Thinking out loud. Only words that can't be part of a title.
        sub(#" (?:u+h+|u+m+|e+r+m+|h+m+)(?= )"#, "")
        sub(#"(?<= (?:for|play|search|find)) like(?= (?:that|this|some|uh) )"#, "")
        t = t.trimmingCharacters(in: .whitespaces)

        var app: String?, newTab = false, youtube = onYouTube, more = true
        while more {
            more = false
            while take(#"(?:and|then|so|now|next|after that|go and|go(?= (?:search|find|look|play|open|watch|put) ))\s+"#) != nil {}
            if let b = take(#"(?:open|launch|start|go to|switch to|use)(?: up)? (?:my |the )?"# + browser + #"(?= |$)"#) { app = b; more = true }
            if let b = take(#"(?:in|on) (?:my |the )?"# + browser + #"(?= |$)"#) { app = b; more = true }
            if take(#"(?:(?:open|make|create|start)(?: up)? )?(?:in )?(?:a |another )?new tab(?= |$)"#) != nil { newTab = true; more = true }
            if take(#"search (?:on )?youtube for "#) != nil { youtube = true; t = "search for " + t; continue }
            if take(#"(?:open|go to|go on|go|visit|search(?: for| up)?|look up|pull up|load|type)(?: up)? (?:the )?youtube(?:\.com| dot com)?(?= in | on |$| (?:and|then|so|go|search|find|look|play|put|watch) )"#) != nil { youtube = true; more = true }
        }

        var play = false
        let tail = [#"\s+(?:i guess|as ?well|too|also|please|right away)$"#, #"\s+(?:in|on) (?:a |another )?new tab$"#, #"\s+(?:on|from|in) youtube(?:\.com)?$"#,
                    #"(?:\s+(?:and|then|just))*\s+(?:play|start|click|click on|open|watch|put on)\s+(?:it|that|that one|this|the (?:first|top) (?:one|video|result|song)|the (?:song|video|first))$"#]
        var cut = true
        while cut {
            cut = false
            for (i, p) in tail.enumerated() {
                guard let r = t.range(of: p, options: .regularExpression) else { continue }
                if i == 1 { newTab = true }; if i == 2 { youtube = true }; if i == 3 { play = true }
                t = String(t[..<r.lowerBound]); cut = true
            }
        }

        if take(#"(?:play|put on|watch|listen to)(?: me| us)? "#) != nil { play = true }
        else if take(#"(?:search(?: up)?|look up|look|find)(?: me)?(?: for)? "#) == nil { return nil }
        _ = take(#"(?:that|this) "#)
        _ = take(#"(?:the |a )?(?:song|video|track)(?: called| named)? "#)
        let q = t, words = q.split(separator: " ")
        guard youtube, !words.isEmpty, words.count <= 14, !["it", "that", "this", "music", "something", "a video", "the video", "a song", "the song", "video", "song", "youtube", "again"].contains(q),
              !q.hasPrefix("the first "), !q.hasPrefix("the next "), !["for", "the", "a", "and", "by", "to", "of", "with"].contains(String(words.last!)),
              // Something else to do as well: not only a video.
              q.range(of: #"\b(?:and|then) (?:then )?(?:"# + actions + #")\b"#, options: .regularExpression) == nil else { return nil }
        var out: [Intent] = []
        if let app, app != "browser" { out.append(.openApp(app)) }
        if newTab { out.append(.newTab) }
        out.append(play ? .playVideo(q) : .openURL(IntentParser.siteSearch("youtube", q)))
        return out
    }

    /// The first real video on YouTube's results page (ads are written differently there).
    public static func top(in page: String) -> (id: String, title: String)? {
        guard let r = page.range(of: #""videoRenderer":\{"videoId":"[\w-]{11}""#, options: .regularExpression) else { return nil }
        let id = String(page[r].dropLast().suffix(11)), rest = page[r.upperBound...].prefix(6000)
        guard let t = rest.range(of: #""title":\{"runs":\[\{"text":"(?:\\.|[^"\\])*""#, options: .regularExpression) else { return nil }
        let quoted = rest[t].dropFirst(#""title":{"runs":[{"text":"#.count)
        return (id, (try? JSONDecoder().decode(String.self, from: Data(quoted.utf8))) ?? "")
    }
}

/// For small models on this Mac: the controls worth reading. Every line less is time saved at every step.
public enum ShortList {
    public static func pick(_ items: [(role: String, label: String)], task: String, limit: Int) -> [Int] {
        func words(_ s: String) -> Set<String> { Set(s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count > 2 }) }
        let wanted = words(task).subtracting(["the", "and", "then", "open", "for", "that", "this", "with"])
        var seen = Set<String>(), rank: [(score: Int, at: Int)] = []
        for (i, e) in items.enumerated() {
            let field = ["textfield", "textarea", "search", "combobox"].contains(e.role)
            if e.label.isEmpty && !field { continue }
            if !seen.insert(e.role + "|" + e.label.lowercased()).inserted { continue }
            rank.append((field ? 3 : !words(e.label).isDisjoint(with: wanted) ? 2 : e.role == "text" ? 0 : 1, i))
        }
        return rank.sorted { $0.score != $1.score ? $0.score > $1.score : $0.at < $1.at }.prefix(limit).map(\.at).sorted()
    }
}
