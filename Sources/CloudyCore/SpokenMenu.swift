import Foundation

/// Matches what you said to a command in the front app's menus ("deselect", "show the rulers", "open a new canvas").
/// Strict on purpose: only a clear, single match counts. Anything else goes to the AI.
public enum SpokenMenu {
    /// Lists of your own things, not commands: "open reddit" must not pick an old history entry.
    public static let skipped: Set<String> = ["apple", "history", "bookmarks", "favorites", "profiles", "services"]

    private static let polite: Set<String> = ["please", "just", "now", "cloudy", "ok", "okay"]
    private static let articles: Set<String> = ["the", "a", "an", "my", "this"]
    private static let verbs: Set<String> = ["click", "press", "choose", "select", "open", "hit", "pick", "run", "use", "do", "show", "tap"]

    static func forms(_ request: String) -> [[String]] {
        var w = ScreenMatch.words(request.replacingOccurrences(of: "&", with: " and ")).filter { !polite.contains($0) }
        for lead in [["can", "you"], ["could", "you"], ["i", "want", "to"], ["let", "s"], ["go", "to"], ["go", "ahead", "and"]] where w.starts(with: lead) { w.removeFirst(lead.count) }
        var out = [w]
        let bare = w.filter { !articles.contains($0) }
        out.append(bare)
        // "Click on layers", "choose export as".
        if bare.count > 1, verbs.contains(bare[0]) {
            var r = Array(bare.dropFirst())
            if r.count > 1, r[0] == "on" { r.removeFirst() }
            if r.count > 1, ["menu", "option", "command"].contains(r[r.count - 1]) { r.removeLast() }
            out.append(r)
        }
        return out.filter { !$0.isEmpty }
    }

    /// "Show Grid" and "Hide Grid" are one command that renames itself, so both count as the same.
    /// The answer always carries the name you asked for; the live menu decides if it's there right now.
    private static let toggles = ["hide": "show", "unlock": "lock", "disable": "enable"]
    private static func plain(_ w: [String]) -> [String] { w.first.flatMap { toggles[$0] }.map { [$0] + w.dropFirst() } ?? w }

    /// "Show Grid" → "Hide Grid", to tell "already on" from "not there".
    public static func opposite(of name: String) -> String? {
        guard let first = name.split(separator: " ").first.map(String.init) else { return nil }
        let k = first.lowercased()
        guard let o = toggles[k] ?? toggles.first(where: { $0.value == k })?.key else { return nil }
        return o.prefix(1).uppercased() + o.dropFirst() + name.dropFirst(first.count)
    }

    public static func match(_ request: String, in paths: [[String]]) -> [String]? {
        let keyed = paths.map { ($0, $0.map { ScreenMatch.words($0.replacingOccurrences(of: "&", with: " and ")) }) }
        for f in forms(request) {
            let isToggle = f.count > 1 && (toggles[f[0]] != nil || toggles.values.contains(f[0]))
            for test in [{ (k: [[String]]) in k.last ?? [] }, { k in k.suffix(2).flatMap { $0 } }, { k in k.flatMap { $0 } }] {
                let hits = keyed.filter { isToggle ? plain(test($0.1)) == plain(f) : test($0.1) == f }
                guard let hit = best(hits.map(\.0), for: f) else {
                    if hits.isEmpty { continue }
                    return nil
                }
                if isToggle, let last = hit.last, let first = ScreenMatch.words(last).first, first != f[0], plain([first]) == plain([f[0]]) {
                    return hit.dropLast() + [f[0].prefix(1).uppercased() + f[0].dropFirst() + last.dropFirst(first.count)]
                }
                return hit
            }
        }
        return newFile(request, in: keyed)
    }

    /// The same name in several places: the one nearest the top, or the one whose menu you named.
    private static func best(_ hits: [[String]], for f: [String]) -> [String]? {
        guard hits.count > 1, let least = hits.map(\.count).min() else { return hits.first }
        let near = hits.filter { $0.count == least }
        if near.count == 1 { return near[0] }
        // Illustrator has View > Rulers > Show Rulers and View > Perspective Grid > Show Rulers.
        let named = near.filter { p in p.count > 1 && Set(ScreenMatch.words(p[p.count - 2])).isSubset(of: Set(f)) }
        return named.count == 1 ? named[0] : nil
    }

    /// "Open a new canvas", "make a blank document": every app calls it something else, but it's File > New.
    private static func newFile(_ request: String, in keyed: [([String], [[String]])]) -> [String]? {
        guard let w = forms(request).dropFirst().first else { return nil }
        let r = w.filter { !["open", "create", "make", "start", "me", "give", "click", "up", "set"].contains($0) }
        let things: Set<String> = ["canvas", "document", "doc", "file", "project", "drawing"]
        guard r.count >= 2, things.contains(r[r.count - 1]), r.dropLast().allSatisfy({ ["new", "blank", "empty"].contains($0) }) else { return nil }
        let file = keyed.filter { $0.1.first == ["file"] && $0.1.count == 2 }
        for t in [["new"], ["new", r[r.count - 1]], ["new", "document"], ["new", "file"], ["new", "project"]] {
            if let hit = file.first(where: { $0.1.last == t }) { return hit.0 }
        }
        return nil
    }
}
