import Foundation

/// Plans how a scroll should feel: a list of small pixel deltas, one per frame,
/// that follow an ease-in-out curve so apps animate like a real trackpad swipe.
public struct ScrollPlan: Equatable, Sendable {
    /// Signed pixel deltas, one per frame. Positive = content moves down (scrolling down the page).
    public var frames: [Int]
    public var frameInterval: TimeInterval
    /// Pause between repeated steps ("scroll down 3 times").
    public var repeatPause: TimeInterval
    public var repeats: Int

    public var total: Int { frames.reduce(0, +) }
    public var duration: TimeInterval { Double(frames.count) * frameInterval }

    public init(frames: [Int], frameInterval: TimeInterval, repeatPause: TimeInterval, repeats: Int) {
        self.frames = frames
        self.frameInterval = frameInterval
        self.repeatPause = repeatPause
        self.repeats = repeats
    }
}

public enum ScrollPlanner {
    public static let frameInterval: TimeInterval = 1.0 / 60.0

    /// Distance as a share of the visible height, and how long it takes.
    public static func feel(for amount: ScrollAmount) -> (viewports: Double, duration: TimeInterval) {
        switch amount {
        case .little: return (0.35, 0.45)
        case .page: return (0.8, 0.70)
        case .fast: return (2.5, 0.50)
        case .edge: return (0, 0)          // handled with keys/JS, not wheel frames
        case .continuous: return (0, 0)    // handled by a steady ticker
        }
    }

    /// Speed for "keep scrolling" (points per second).
    public static let continuousSpeed: Double = 250

    public static func plan(_ request: ScrollRequest, viewportHeight: Double) -> ScrollPlan {
        let (viewports, duration) = feel(for: request.amount)
        let distance = max(40, viewportHeight) * viewports
        let frames = easedDeltas(distance: distance, duration: duration)
        let sign = request.direction == .down ? 1 : -1
        return ScrollPlan(frames: frames.map { $0 * sign }, frameInterval: frameInterval,
                          repeatPause: 0.3, repeats: request.times)
    }

    /// Splits `distance` into per-frame integer steps following sine ease-in-out.
    /// Rounding is carried so the sum is exact.
    public static func easedDeltas(distance: Double, duration: TimeInterval) -> [Int] {
        let count = max(1, Int((duration / frameInterval).rounded()))
        var out: [Int] = []
        out.reserveCapacity(count)
        var emitted = 0
        for i in 1...count {
            let t = Double(i) / Double(count)
            let target = Int((distance * easeInOut(t)).rounded())
            out.append(target - emitted)
            emitted = target
        }
        return out
    }

    /// Sine ease-in-out: gentle start, smooth peak, soft landing (like a trackpad swipe).
    public static func easeInOut(_ t: Double) -> Double {
        -(cos(Double.pi * t) - 1) / 2
    }
}
