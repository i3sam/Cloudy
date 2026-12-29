import Foundation

/// Decides whether an action needs the user's OK first. Enforced in code, not left to the AI.
public enum Safety {
    public enum Verdict: Equatable, Sendable {
        case allow
        case confirm(String)   // one-line question to show the user
    }

    static let riskyWords: [(String, String)] = [
        ("send", "Send this?"), ("submit", "Submit this?"), ("post", "Post this?"), ("publish", "Publish this?"),
        ("tweet", "Post this?"), ("reply", "Send this reply?"), ("delete", "Delete this?"), ("remove", "Remove this?"),
        ("trash", "Move to Trash?"), ("empty trash", "Empty the Trash?"), ("erase", "Erase this?"),
        ("buy", "Buy this?"), ("purchase", "Purchase this?"), ("pay", "Pay?"), ("checkout", "Check out?"),
        ("check out", "Check out?"), ("place order", "Place this order?"), ("order now", "Place this order?"),
        ("transfer", "Make this transfer?"), ("confirm payment", "Confirm this payment?"), ("subscribe", "Subscribe?"),
        ("sign out", "Sign out?"), ("log out", "Log out?"), ("uninstall", "Uninstall this?"), ("format", "Format this?"),
        ("unsubscribe", "Unsubscribe?"), ("decline", "Decline?"), ("accept", "Accept?"),
        ("quit", "Quit?"), ("discard", "Discard?"), ("leave", "Leave?"), ("don't save", "Don't save?"), ("block", "Block?"),
        ("restart", "Restart?"), ("shut down", "Shut down?"), ("end call", "End the call?"), ("hang up", "Hang up?"),
    ]

    /// Clicking an element: look at its label.
    public static func checkClick(label: String?, role: String?) -> Verdict {
        guard let l = label?.lowercased(), !l.isEmpty else { return .allow }
        let words = l.trimmingCharacters(in: .whitespacesAndNewlines)
        guard words.count <= 40 else { return .allow }   // a whole paragraph is content, not a button
        for (w, _) in riskyWords where containsWord(words, w) {
            let shown = label!.trimmingCharacters(in: .whitespacesAndNewlines)
            return .confirm("Click “\(shown.count > 40 ? String(shown.prefix(40)) + "…" : shown)”?")
        }
        return .allow
    }

    /// After typing something, a button like “Comment” or a nameless icon beside a chat box is how it gets sent.
    public static func checkClickAfterTyping(label: String?, place: String) -> Verdict {
        let l = (label ?? "").lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if ["comment", "add comment", "share", "share now", "save changes", "done", "reply all"].contains(l) { return .confirm("Click “\(label!.trimmingCharacters(in: .whitespacesAndNewlines))”? It may post what was typed.") }
        if l.isEmpty, isMessaging(place) || isSocial(place) { return .confirm("Click this button? It may send what was typed.") }
        return .allow
    }

    /// Your iPhone, seen through iPhone Mirroring. Which app is open there is unknown, so it gets the careful rules of a chat.
    public static let phone = "iPhone Mirroring"
    static func isPhone(_ place: String) -> Bool { place.hasPrefix(phone) }

    /// Tapping on the iPhone can ring someone straight away.
    public static func checkTap(label: String?, place: String) -> Verdict {
        guard isPhone(place), let l = label?.trimmingCharacters(in: .whitespacesAndNewlines), !l.isEmpty, l.split(separator: " ").count <= 3,
              ["call", "video call", "audio", "facetime", "ring", "install", "reset", "go live", "slide to power off"].contains(where: { containsWord(l.lowercased(), $0) }) else { return .allow }
        return .confirm("Tap “\(l)” on your iPhone?")
    }

    static func isSocial(_ place: String) -> Bool {
        let p = place.lowercased()
        return ["instagram", "reddit", "tiktok", "twitter", "//x.com", "linkedin", "threads.", "snapchat", "facebook"].contains { p.contains($0) }
    }

    enum Field { case sends, searches }
    /// What Return does in a text box, going by its name.
    static func field(_ label: String?) -> Field? {
        guard let l = label?.lowercased(), !l.isEmpty else { return nil }
        // “Message #search-help” is a message box, so this comes first.
        if ["message", "comment", "reply", "join the conversation", "write a", "send a", "say something", "type a message"].contains(where: { l.hasPrefix($0) || l.hasPrefix("add a " + $0) || l.hasPrefix("add " + $0) || l.hasPrefix("your " + $0) }) { return .sends }
        if ["search", "find", "where would you like to go", "jump to", "filter", "address"].contains(where: { l.contains($0) }) { return .searches }
        return nil
    }

    /// Typing: never type into password fields without the user.
    public static func checkType(role: String?, subrole: String?) -> Verdict {
        if role == "AXSecureTextField" || subrole == "AXSecureTextField" { return .confirm("Type into a password field?") }
        return .allow
    }

    /// Key presses that send or delete.
    public static func checkKeys(_ keys: String, appName: String?, field label: String? = nil) -> Verdict {
        let k = keys.lowercased()
        if k == "cmd+return" || k == "cmd+enter" { return .confirm("Send this?") }
        if k == "cmd+delete" || k == "cmd+shift+delete" { return .confirm("Delete this?") }
        if k == "cmd+opt+esc" { return .confirm("Force quit apps?") }
        if ["return", "enter", "\n"].contains(k) {
            switch field(label) {
            case .sends?: return .confirm("Send this?")
            case .searches?: return .allow
            case nil: if isMessaging(appName ?? "") { return .confirm("Send this message?") }
            }
        }
        return .allow
    }

    /// place: app name, window title and web address. Covers chat apps and chats inside a browser.
    public static func isMessaging(_ place: String) -> Bool {
        if isPhone(place) { return true }
        let p = place.lowercased()
        return ["messages", "slack", "discord", "whatsapp", "telegram", "mail", "teams", "signal", "messenger", "instagram", "tiktok.com/messages",
                "facebook.com", "linkedin.com/messaging", "outlook", "chat.google.com", "/messages", "/chat"].contains { p.contains($0) }
    }

    static func containsWord(_ text: String, _ word: String) -> Bool {
        let pattern = "\\b" + NSRegularExpression.escapedPattern(for: word) + "\\b"
        return text.range(of: pattern, options: .regularExpression) != nil
    }
}
