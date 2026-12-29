import Foundation

/// Finds the control someone means by its words, the way a person would: "Black Ball" is "NBA YoungBoy - Blackball (Official Video)".
/// This is what lets the AI plan a whole task before it has seen every page.
public enum NameMatch {
    /// Where the best match is, or nil when nothing fits well enough.
    /// `field`: looking for something to type in. `inBrowser`: a tab's title repeats the page's words, so it only counts when a tab is meant.
    public static func best(_ name: String, in items: [(role: String, label: String)], field: Bool = false, inBrowser: Bool = false) -> Int? {
        let all = ScreenMatch.words(name), core = all.filter { !ScreenMatch.fluff.contains($0) }
        let want = core.isEmpty ? all : core
        guard !want.isEmpty else { return nil }
        let fields: Set<String> = ["textfield", "textarea", "search", "combobox"], wantsTab = all.contains("tab")
        var top: (score: Double, at: Int)?
        for (i, e) in items.enumerated() {
            let isField = fields.contains(e.role)
            if field != isField { continue }
            let have = ScreenMatch.words(e.label)
            guard !have.isEmpty else { continue }
            if inBrowser, !wantsTab, e.role == "tab" || e.role == "radio" { continue }
            let set = Set(have), joined = have.joined()
            // "blackball" is also "black ball", but "art" is not "start".
            let found = want.filter { w in set.contains(w) || (w.count > 4 && joined.contains(w)) }.count
            let glued = want.joined().count > 4 && joined.contains(want.joined())
            let share = glued ? 1 : Double(found) / Double(want.count)
            guard share >= (want.count <= 2 ? 1 : 0.6) else { continue }
            var s = share * 10
            if have == want || have == all || joined == want.joined() { s += 4 } else if have.starts(with: want) { s += 1.5 }
            s -= min(2, Double(max(0, have.count - want.count)) * 0.1)
            if !field, ["button", "link", "row", "cell", "menuitem", "checkbox", "switch", "popup", "tab", "radio"].contains(e.role) { s += 2 }
            if top == nil || s > top!.score + 0.001 { top = (s, i) }
        }
        return top?.at
    }
}
