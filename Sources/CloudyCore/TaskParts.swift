import Foundation

/// Longer requests: "open my mail, find the invoice from Dana and add it to my notes" is three things, and all of them have to happen.
public enum TaskParts {
    private static let verbs = "open|go|search|find|look|click|press|play|write|type|send|reply|copy|paste|add|make|create|save|read|tell|show|summari[sz]e|compare|check|pick|choose|select|close|move|rename|delete|download|upload|book|fill|sort|turn|set|change|put|draw|email|text|message|post|scroll|start|give|translate|list|draft|order|schedule|export|share"

    /// The steps the person said, in order. One entry for a simple request.
    public static func split(_ text: String) -> [String] {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for p in [#"[,.;]?\s+(?:and )?(?:then|after that|afterwards|next|finally|once (?:that's|that is|it's) done),?\s+"#,
                  #"[.;]\s+(?=[A-Z])"#,
                  #",?\s+and\s+(?=(?:"# + verbs + #")\b)"#, #",\s+(?=(?:"# + verbs + #")\b)"#] {
            t = t.replacingOccurrences(of: p, with: "\n", options: p.hasPrefix(#"[.;]"#) ? .regularExpression : [.regularExpression, .caseInsensitive])
        }
        return t.split(separator: "\n").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " ,.;")) }.filter { $0.count > 1 }
    }

    public static func isLong(_ text: String) -> Bool { split(text).count > 1 }

    /// What the AI is told about a longer request. Empty for a simple one.
    public static func brief(_ text: String) -> String {
        let p = split(text)
        guard p.count > 1 else { return "" }
        return "This task has \(p.count) parts. Do all of them, in order, before calling done:\n" + p.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
            + "\nAfter each part, look at the new screen to see that it worked. If a part fails, try another way before moving on. Only call done when the screen shows the last part is finished, or say plainly which part you couldn't do."
    }
}
