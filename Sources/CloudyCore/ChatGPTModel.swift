import Foundation

/// Which ChatGPT model to use. Free and paid accounts have different ones, and asking for one you don't have fails every request.
public struct ChatGPTModel: Equatable, Sendable {
    public let id: String
    /// Quicker answers, where the plan has them.
    public let fast: Bool

    /// Best for using a computer first.
    static let preferred = ["gpt-6.1-terra"]

    /// `list` is what the account says it has. `chosen` is only used if it's really there.
    public static func pick(from list: [[String: Any]], chosen: String? = nil) -> ChatGPTModel? {
        func id(_ m: [String: Any]) -> String { m["model"] as? String ?? m["id"] as? String ?? "" }
        let usable = list.filter { !id($0).isEmpty && $0["hidden"] as? Bool != true && ($0["inputModalities"] as? [String])?.contains("image") != false }
        let best = ([chosen].compactMap { $0 } + preferred).lazy.compactMap { want in list.first { id($0) == want } }.first
        guard let m = best ?? usable.first(where: { $0["isDefault"] as? Bool == true }) ?? usable.first else { return nil }
        return ChatGPTModel(id: id(m), fast: (m["serviceTiers"] as? [[String: Any]] ?? []).contains { $0["id"] as? String == "priority" })
    }
}
