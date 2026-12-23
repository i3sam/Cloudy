import Foundation

/// The AI account's own limit, said in one short line instead of a paragraph of links.
public enum UsageLimit {
    public static func plain(_ message: String) -> String? {
        let m = message.lowercased()
        guard m.contains("usage limit") || m.contains("rate limit") || m.contains("insufficient_quota") else { return nil }
        var when = ""
        if let r = message.range(of: #"try again (at|in) [^.]+"#, options: [.regularExpression, .caseInsensitive]) {
            when = " Try again " + message[r].dropFirst("try again ".count) + "."
        }
        return "Your AI account hit its usage limit." + when + " Quick commands still work."
    }
}
