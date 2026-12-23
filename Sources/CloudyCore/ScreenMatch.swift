import CoreGraphics
import Foundation

/// Text read off the screen picture itself (works in every app, even ones that describe nothing to macOS).
public struct SeenText: Equatable, Sendable {
    public var text: String
    public var frame: CGRect
    public init(_ text: String, _ frame: CGRect) { self.text = text; self.frame = frame }
}

public enum ScreenMatch {
    static func words(_ s: String) -> [String] {
        s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
    static let fluff: Set<String> = ["the", "a", "an", "on", "button", "icon", "link", "tab", "menu", "option", "that", "says", "called", "my", "please"]

    /// The one piece of text on screen with this name. Nil when it's not there, or when two spots fit equally well (the AI decides then).
    public static func find(_ name: String, in seen: [SeenText]) -> SeenText? {
        let all = words(name)
        let q = all.filter { !fluff.contains($0) }.isEmpty ? all : all.filter { !fluff.contains($0) }
        guard !q.isEmpty, q.joined().count >= 2 else { return nil }
        func score(_ t: SeenText) -> Int {
            let w = words(t.text)
            if w == q || w == all { return 3 }
            if w.joined() == q.joined() { return 3 }                       // "Sign up" / "Signup"
            if w.count <= q.count + 2, Array(w.prefix(q.count)) == q { return 2 }
            return 0
        }
        let hits = seen.map { ($0, score($0)) }.filter { $0.1 > 0 }
        guard let top = hits.map(\.1).max() else { return nil }
        let best = hits.filter { $0.1 == top }.map(\.0)
        return best.count == 1 ? best[0] : nil
    }

    /// Same control as before, even if a badge changed ("Notifications" / "Notifications, 3 unread").
    public static func sameControl(_ now: String, as learned: String) -> Bool {
        let a = words(now).filter { Int($0) == nil }, b = words(learned)
        return !b.isEmpty && Array(a.prefix(b.count)) == b && a.count <= b.count + 2
    }

    /// Text the app didn't already describe.
    public static func extra(_ seen: [SeenText], besides known: [(label: String, frame: CGRect)]) -> [SeenText] {
        seen.filter { s in
            let w = words(s.text)
            guard !w.isEmpty else { return false }
            return !known.contains { k in
                k.frame.insetBy(dx: -6, dy: -6).contains(CGPoint(x: s.frame.midX, y: s.frame.midY)) && k.frame.width < 900
                    && (words(k.label) == w || k.label.lowercased().contains(s.text.lowercased()))
            }
        }
    }
}

/// Turns a few points into a smooth series of mouse positions.
public enum StrokePath {
    /// [x1, y1, x2, y2, …] → points. Nil unless there are at least two.
    public static func points(_ n: [Double]) -> [CGPoint]? {
        guard n.count >= 4, n.count % 2 == 0, n.count <= 800, n.allSatisfy(\.isFinite) else { return nil }
        return stride(from: 0, to: n.count, by: 2).map { CGPoint(x: n[$0], y: n[$0 + 1]) }
    }

    public static func length(_ p: [CGPoint]) -> Double {
        zip(p, p.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
    }

    /// Long enough to look like a hand, short enough not to wait for.
    public static func duration(_ p: [CGPoint]) -> Double { min(2.5, max(0.25, length(p) / 1500)) }

    /// `count` evenly spaced positions along the path; always ends exactly on the last point.
    public static func sample(_ p: [CGPoint], count: Int) -> [CGPoint] {
        let total = length(p)
        guard total > 0, count > 1, let last = p.last else { return p }
        var out: [CGPoint] = [], seg = 0, before = 0.0
        for i in 1...count {
            let want = total * Double(i) / Double(count)
            while seg < p.count - 2, before + hypot(p[seg + 1].x - p[seg].x, p[seg + 1].y - p[seg].y) < want {
                before += hypot(p[seg + 1].x - p[seg].x, p[seg + 1].y - p[seg].y); seg += 1
            }
            let a = p[seg], b = p[seg + 1], l = hypot(b.x - a.x, b.y - a.y)
            let u = l == 0 ? 1 : min(1, (want - before) / l)
            out.append(CGPoint(x: a.x + (b.x - a.x) * u, y: a.y + (b.y - a.y) * u))
        }
        out[out.count - 1] = last
        return out
    }
}

/// Finds a menu item however it was named: "New…", "new", "Export As".
public enum MenuMatch {
    public static func same(_ a: String, _ b: String) -> Bool { key(a) == key(b) }
    static func key(_ s: String) -> String { ScreenMatch.words(s.replacingOccurrences(of: "&", with: " and ")).joined(separator: " ") }
    public static func index(of name: String, in titles: [String]) -> Int? {
        if let i = titles.firstIndex(where: { same($0, name) }) { return i }
        let q = key(name)
        guard q.count >= 3 else { return nil }
        let starts = titles.indices.filter { key(titles[$0]).hasPrefix(q + " ") }
        return starts.count == 1 ? starts[0] : nil
    }
}
