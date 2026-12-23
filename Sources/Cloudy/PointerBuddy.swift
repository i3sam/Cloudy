import SwiftUI

/// Cloudy: a crisp sky-blue arrow pointer with a tiny cloud buddy riding at its tail.
/// Drawn from the same vector as the design mockups (viewBox 26 4 74 58). The arrow tip is the hotspot.
struct PointerBuddy: View {
    var mood: AppState.Mood = .idle
    var scale: CGFloat = 1
    var showPointer = true

    static let baseSize = CGSize(width: 74, height: 58)
    /// Where the click lands, relative to the view's top-left, at scale 1.
    static let hotspot = CGPoint(x: 4, y: 4)

    var body: some View {
        ZStack(alignment: .topLeading) {
            if showPointer {
                ArrowShape()
                    .fill(Theme.sky500)
                    .overlay(ArrowShape().stroke(.white, style: StrokeStyle(lineWidth: 2.6 * scale, lineJoin: .round)))
                    .shadow(color: Theme.ink.opacity(0.22), radius: 2 * scale, y: 1.5 * scale)
            }
            CloudShape()
                .fill(.white)
                .shadow(color: Theme.ink.opacity(0.14), radius: 0.8 * scale, y: 0.6 * scale)
                .shadow(color: Theme.sky500.opacity(0.30), radius: 6 * scale, y: 4 * scale)
            Face(mood: mood)
        }
        .frame(width: Self.baseSize.width * scale, height: Self.baseSize.height * scale)
        .animation(.easeInOut(duration: 0.18), value: mood)
    }
}

/// Maps the design's viewBox coordinates into a rect.
private struct VB {
    let rect: CGRect
    var s: CGFloat { rect.width / 74 }
    func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + (x - 26) * s, y: rect.minY + (y - 4) * s) }
    func r(_ v: CGFloat) -> CGFloat { v * s }
}

struct ArrowShape: Shape {
    func path(in rect: CGRect) -> Path {
        let v = VB(rect: rect)
        var p = Path()
        p.move(to: v.p(30, 8))
        p.addLine(to: v.p(30, 44))
        p.addLine(to: v.p(39.5, 35))
        p.addLine(to: v.p(46, 49))
        p.addLine(to: v.p(52, 46.3))
        p.addLine(to: v.p(45.6, 32.6))
        p.addLine(to: v.p(58.5, 32.6))
        p.closeSubpath()
        return p
    }
}

struct CloudShape: Shape {
    func path(in rect: CGRect) -> Path {
        let v = VB(rect: rect)
        var p = Path()
        func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) {
            let c = v.p(x, y)
            p.addEllipse(in: CGRect(x: c.x - v.r(r), y: c.y - v.r(r), width: v.r(r * 2), height: v.r(r * 2)))
        }
        circle(66, 49, 8)
        circle(78, 43, 10.5)
        circle(90, 48.5, 7.5)
        let o = v.p(58, 46)
        p.addRoundedRect(in: CGRect(x: o.x, y: o.y, width: v.r(40), height: v.r(13)), cornerSize: CGSize(width: v.r(6.5), height: v.r(6.5)))
        return p
    }
}

/// The buddy's face. Small, but every mood reads clearly.
private struct Face: View {
    let mood: AppState.Mood
    var body: some View {
        Canvas { ctx, size in
            let v = VB(rect: CGRect(origin: .zero, size: size))
            let ink = GraphicsContext.Shading.color(Theme.ink)
            func capsule(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
                let o = v.p(x, y)
                ctx.fill(Path(roundedRect: CGRect(x: o.x, y: o.y, width: v.r(w), height: v.r(h)), cornerRadius: v.r(w / 2)), with: ink)
            }
            func arc(_ x: CGFloat, _ y: CGFloat, w: CGFloat, lift: CGFloat, line: CGFloat) {
                var path = Path()
                path.move(to: v.p(x, y))
                path.addQuadCurve(to: v.p(x + w, y), control: v.p(x + w / 2, y + lift))
                ctx.stroke(path, with: ink, style: StrokeStyle(lineWidth: v.r(line), lineCap: .round))
            }
            func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ color: Color) {
                let c = v.p(x, y)
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - v.r(r), y: c.y - v.r(r), width: v.r(r * 2), height: v.r(r * 2))), with: .color(color))
            }
            // Blush
            dot(69.5, 53.5, 1.6, Theme.blush.opacity(0.6))
            dot(88, 53.5, 1.6, Theme.blush.opacity(0.6))

            switch mood {
            case .idle:
                capsule(73.2, 46, 3.2, 5); capsule(81.2, 46, 3.2, 5)
            case .listen:
                capsule(73.6, 44.4, 3.2, 5); capsule(81.6, 44.4, 3.2, 5)
            case .think:
                capsule(71.8, 46.2, 3.2, 4.8); capsule(79.8, 46.2, 3.2, 4.8)
                dot(94, 36, 2, Theme.sky400); dot(98.5, 31, 1.4, Theme.sky300); dot(101.5, 27, 1, Theme.sky200)
            case .happy:
                arc(72.6, 49.6, w: 4.4, lift: -3.4, line: 1.6); arc(80.6, 49.6, w: 4.4, lift: -3.4, line: 1.6)
                arc(76.6, 53, w: 4.4, lift: 1.7, line: 1.3)
            case .worried:
                capsule(73.4, 46.6, 3, 4.4); capsule(81.2, 46.6, 3, 4.4)
                var b = Path(); b.move(to: v.p(72.4, 43.6)); b.addLine(to: v.p(76, 44.9))
                b.move(to: v.p(85.2, 43.6)); b.addLine(to: v.p(81.6, 44.9))
                ctx.stroke(b, with: ink, style: StrokeStyle(lineWidth: v.r(1.3), lineCap: .round))
                arc(77, 54, w: 3.6, lift: -1.3, line: 1.2)
            case .wide:
                dot(74.8, 48.4, 2.7, Theme.ink); dot(82.8, 48.4, 2.7, Theme.ink)
                dot(75.8, 47.3, 0.95, .white); dot(83.8, 47.3, 0.95, .white)
                dot(78.8, 53.8, 1.1, Theme.ink)
            case .focus:
                arc(72.8, 49, w: 4, lift: 1.6, line: 1.6); arc(80.8, 49, w: 4, lift: 1.6, line: 1.6)
            }
        }
        .allowsHitTesting(false)
    }
}

/// Just the little cloud (no pointer), used in the Island and Settings.
struct CloudBadge: View {
    var mood: AppState.Mood = .idle
    var size: CGFloat = 26
    var body: some View {
        // The cloud occupies x 58–98, y 32–59 of the viewBox; crop to it.
        let k = size / 40
        PointerBuddy(mood: mood, scale: k, showPointer: false)
            .offset(x: -32 * k, y: -28 * k)
            .frame(width: size, height: size * 0.7, alignment: .topLeading)
    }
}
