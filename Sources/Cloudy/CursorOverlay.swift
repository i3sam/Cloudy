import AppKit
import QuartzCore
import SwiftUI

// MARK: - Flight

/// One flight of Cloudy's pointer: a quadratic Bézier that arcs up the screen
/// toward the target. Global top-left points. Pure math.
struct Flight {
    var start: CGPoint
    var control: CGPoint
    var end: CGPoint
    var duration: Double
    var startTime: Double

    /// Fast but still visible: ~0.2 s across a window, never more than 0.42 s.
    static func duration(_ d: CGFloat) -> Double { min(max(Double(d) / 3600, 0.12), 0.28) }

    static func plan(from s: CGPoint, to t: CGPoint, at time: Double) -> Flight {
        let dx = t.x - s.x, dy = t.y - s.y
        let d = max(0.001, hypot(dx, dy))
        let mid = CGPoint(x: (s.x + t.x) / 2, y: (s.y + t.y) / 2)
        var n = CGPoint(x: -dy / d, y: dx / d)          // a unit normal…
        if n.y > 0 { n = CGPoint(x: -n.x, y: -n.y) }    // …pointing up the screen
        let lift = min(d * 0.2, 90)
        return Flight(start: s, control: CGPoint(x: mid.x + n.x * lift, y: mid.y + n.y * lift),
                      end: t, duration: duration(d), startTime: time)
    }

    static func ease(_ u: Double) -> Double { u < 0.5 ? 4 * u * u * u : 1 - pow(-2 * u + 2, 3) / 2 }
    func progress(_ t: Double) -> Double { min(max((t - startTime) / duration, 0), 1) }
    func finished(_ t: Double) -> Bool { t >= startTime + duration }

    func point(_ e: Double) -> CGPoint {
        let a = (1 - e) * (1 - e), b = 2 * (1 - e) * e, c = e * e
        return CGPoint(x: a * start.x + b * control.x + c * end.x, y: a * start.y + b * control.y + c * end.y)
    }
    func tangent(_ e: Double) -> CGPoint {
        CGPoint(x: 2 * (1 - e) * (control.x - start.x) + 2 * e * (end.x - control.x),
                y: 2 * (1 - e) * (control.y - start.y) + 2 * e * (end.y - control.y))
    }
}

// MARK: - Motion model

/// Cloudy's pointer, 60 times a second. Hidden until a command needs it: then it
/// appears beside your mouse, flies to the target, acts, and fades away when done.
@MainActor @Observable
final class CompanionModel {
    static let shared = CompanionModel()

    var tip: CGPoint = Mouse.location
    var tilt: Double = 0
    var press: Double = 1          // < 1 for a moment when it clicks
    var opacity: Double = 0

    @ObservationIgnored private var flight: Flight?
    @ObservationIgnored private var target: CGPoint?
    @ObservationIgnored private var last: Double = 0
    @ObservationIgnored private var lastPulse = 0
    @ObservationIgnored private var pressAt: Double = -1

    /// How long a flight from here to `p` takes (Pointer waits this long before acting).
    func flightTime(to p: CGPoint) -> Double {
        let from = opacity > 0.05 ? tip : appearPoint
        return Flight.duration(hypot(p.x - from.x, p.y - from.y))
    }

    /// Slides in a straight line, for dragging a slider. The caller also sets the state's cursorPoint to `p`.
    func drag(to p: CGPoint, duration: Double) {
        target = p
        flight = Flight(start: tip, control: CGPoint(x: (tip.x + p.x) / 2, y: (tip.y + p.y) / 2), end: p, duration: duration, startTime: CACurrentMediaTime())
        dragging = true
    }
    @ObservationIgnored private var dragging = false

    /// Sticks to `p` exactly (drawing). The caller also sets the state's cursorPoint to `p`.
    func follow(_ p: CGPoint) { target = p; flight = nil; set(tip: p, tilt: 0) }

    /// Where it appears: just beside your mouse, so you see it set off.
    private var appearPoint: CGPoint { let m = Mouse.location; return CGPoint(x: m.x + 18, y: m.y + 18) }

    func tick(state: AppState) {
        let t = CACurrentMediaTime()
        let dt = last == 0 ? 1.0 / 60 : min(0.05, t - last)
        last = t
        let active = !state.cursorAtHome || state.phase == .working || state.phase == .confirm

        if state.clickPulse != lastPulse { lastPulse = state.clickPulse; pressAt = t }
        let pr = pressAt < 0 ? 1 : (t - pressAt < 0.09 ? 0.82 : (t - pressAt < 0.22 ? 0.82 + (t - pressAt - 0.09) / 0.13 * 0.18 : 1))
        if abs(pr - press) > 0.004 { press = pr }

        if !state.cursorAtHome {
            let goal = state.cursorPoint
            if target != goal {
                if opacity < 0.05 { tip = appearPoint }
                target = goal
                dragging = false
                flight = Flight.plan(from: tip, to: goal, at: t)
            }
        } else { target = nil; flight = nil }

        // Fade in fast, fade out gently.
        let want: Double = active ? 1 : 0
        if opacity != want {
            let step = dt / (want > opacity ? 0.08 : 0.35)
            opacity = want > opacity ? min(want, opacity + step) : max(want, opacity - step)
        }

        if let f = flight {
            let u = f.progress(t), e = Flight.ease(u)
            let tan = f.tangent(e)
            var angle = atan2(tan.y, tan.x) * 180 / .pi + 125
            while angle > 180 { angle -= 360 }
            while angle < -180 { angle += 360 }
            set(tip: f.point(e), tilt: dragging ? 0 : max(-22, min(22, angle * sin(.pi * u) * 0.6)))
            if f.finished(t) { flight = nil; dragging = false; set(tip: f.end, tilt: 0) }
        } else if active && state.phase == .working && (state.step.hasPrefix("Thinking") || state.step.hasPrefix("Looking")) {
            // A gentle wiggle while the AI is thinking.
            set(tip: tip, tilt: sin(t * 9) * 7)
        } else if tilt != 0 {
            set(tip: tip, tilt: 0)
        }
    }

    /// Only publish real changes, so a still pointer costs nothing to draw.
    private func set(tip p: CGPoint, tilt a: Double) {
        if hypot(p.x - tip.x, p.y - tip.y) > 0.25 { tip = p }
        if abs(a - tilt) > 0.2 || (a == 0 && tilt != 0) { tilt = a }
    }
}

// MARK: - Overlay windows

/// Full-screen, click-through panels (one per display) that draw Cloudy's pointer.
@MainActor
final class CursorOverlay {
    private var panels: [FloatingPanel] = []
    private var timer: Timer?
    let state: AppState
    let model = CompanionModel.shared

    init(state: AppState) {
        self.state = state
        rebuild()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.rebuild() }
        }
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { guard let self else { return }; self.model.tick(state: self.state) }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func rebuild() {
        panels.forEach { $0.orderOut(nil) }
        panels = NSScreen.screens.map { screen in
            let p = FloatingPanel(size: screen.frame.size, clickThrough: true)
            p.level = .screenSaver
            p.setFrame(screen.frame, display: false)
            let primaryHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
            let origin = CGPoint(x: screen.frame.minX, y: primaryHeight - screen.frame.maxY)
            let host = NSHostingView(rootView: CompanionLayer(state: state, model: model, origin: origin, size: screen.frame.size))
            host.frame = CGRect(origin: .zero, size: screen.frame.size)
            p.contentView = host
            p.orderFrontRegardless()
            return p
        }
    }
}

// MARK: - Drawing

/// The classic Mac arrow, tip at the top-left corner (0, 0) of a 13 × 20 box.
struct AgentArrowShape: Shape {
    func path(in r: CGRect) -> Path {
        let k = r.width / 13
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * k, y: r.minY + y * k) }
        var path = Path()
        path.move(to: p(0, 0))
        path.addLine(to: p(0, 16.6))
        path.addLine(to: p(4.1, 12.9))
        path.addLine(to: p(6.9, 19.3))
        path.addLine(to: p(9.6, 18.2))
        path.addLine(to: p(6.9, 11.9))
        path.addLine(to: p(12.4, 11.9))
        path.closeSubpath()
        return path
    }
}

/// Cloudy's cursor: a black arrow with a white rim and a soft shadow.
struct AgentArrow: View {
    static let width: CGFloat = 15
    var body: some View {
        AgentArrowShape()
            .fill(Color.black)
            .overlay(AgentArrowShape().stroke(.white, style: StrokeStyle(lineWidth: 1.6, lineJoin: .round)))
            .frame(width: Self.width, height: Self.width * 20 / 13)
            .shadow(color: .black.opacity(0.35), radius: 2.5, x: 0, y: 1.5)
    }
}

private struct CompanionLayer: View {
    var state: AppState
    var model: CompanionModel
    let origin: CGPoint
    let size: CGSize

    var body: some View {
        let tip = CGPoint(x: model.tip.x - origin.x, y: model.tip.y - origin.y)
        let here = tip.x > -40 && tip.y > -40 && tip.x < size.width + 40 && tip.y < size.height + 40
        ZStack(alignment: .topLeading) {
            Color.clear
            if state.cursorVisible && here && model.opacity > 0.01 {
                AgentArrow()
                    .scaleEffect(model.press, anchor: .topLeading)
                    .rotationEffect(.degrees(model.tilt), anchor: .topLeading)
                    .offset(x: tip.x, y: tip.y)
                    .opacity(model.opacity)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .allowsHitTesting(false)
    }
}
