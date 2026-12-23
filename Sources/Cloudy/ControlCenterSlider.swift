import AppKit
import CloudyCore

/// Volume and brightness, done the way you'd do it: Cloudy's cursor opens Control Center,
/// drags the slider and closes it again. Your own mouse never moves.
@MainActor
final class ControlCenterSlider {
    enum Kind: String { case volume, brightness }

    private let pointer: Pointer
    private(set) var busy = false
    init(pointer: Pointer) { self.pointer = pointer }

    /// Drags to a level worked out from the current one (both 0…1). Reports the level it ended on, or nil if there's no slider to use.
    func move(_ kind: Kind, to goal: @escaping (Double) -> Double, _ done: @escaping (Double?) -> Void) {
        guard !busy, let icon = Self.menuIcon(), let r = AX.frame(icon), r.minY >= 0, r.width > 4 else { done(nil); return }
        busy = true
        pointer.fly(to: r.center) { [self] in
            guard AX.perform(icon, kAXPressAction as String) else { busy = false; done(nil); return }
            find(kind, near: r, until: Date().addingTimeInterval(1.2)) { [self] slider in
                guard let slider, let f = AX.frame(slider) else { close(icon, near: r); done(nil); return }
                let from: Double = Self.value(slider) ?? 0.5
                let to = min(1, max(0, goal(from)))
                func knob(_ v: Double) -> CGPoint { CGPoint(x: f.minX + 6 + (f.width - 12) * v, y: f.midY) }
                pointer.fly(to: knob(from)) { [self] in
                    let steps = 14, length = 0.42
                    pointer.drag(to: knob(to), duration: length)
                    for i in 1...steps {
                        DispatchQueue.main.asyncAfter(deadline: .now() + length * Double(i) / Double(steps)) { [self] in
                            let u = Flight.ease(Double(i) / Double(steps))
                            AX.set(slider, kAXValueAttribute, (from + (to - from) * u) as CFNumber)
                            guard i == steps else { return }
                            let end = Self.value(slider)
                            // Leave it up for a beat so you see where it landed.
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [self] in close(icon, near: r) }
                            done(end)
                        }
                    }
                }
            }
        }
    }

    private func close(_ icon: AXUIElement, near r: CGRect) {
        if Self.anySlider(near: r) != nil { AX.perform(icon, kAXPressAction as String) }
        // Check it really closed; a stuck panel would cover your work.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [self] in
            if Self.anySlider(near: r) != nil { AX.perform(icon, kAXPressAction as String) }
            busy = false
        }
    }

    private static func value(_ el: AXUIElement) -> Double? { (AX.attr(el, kAXValueAttribute) as NSNumber?)?.doubleValue }

    private func find(_ kind: Kind, near r: CGRect, until: Date, _ found: @escaping (AXUIElement?) -> Void) {
        if let s = Self.slider(kind, near: r) {
            // Let the panel finish sliding into place, so the cursor lands on the real knob.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { found(s) }
            return
        }
        guard Date() < until else { found(nil); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [self] in find(kind, near: r, until: until, found) }
    }

    /// The Control Center icon in the menu bar.
    private static func menuIcon() -> AXUIElement? {
        guard AX.trusted else { return nil }
        for id in ["com.apple.MenuBarAgent", "com.apple.controlcenter"] {
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first else { continue }
            var stack = AX.children(AX.app(app.realPID)), seen = 0
            while let el = stack.popLast(), seen < 250 {
                seen += 1
                if (AX.attr(el, "AXIdentifier") as String?) == "com.apple.menuextra.controlcenter" { return el }
                var pid: pid_t = 0; AXUIElementGetPid(el, &pid)
                if pid == app.realPID { stack.append(contentsOf: AX.children(el)) }
            }
        }
        return nil
    }

    private static func slider(_ kind: Kind, near r: CGRect) -> AXUIElement? {
        sliders(near: r) { id in kind == .brightness ? id.contains("brightness") && !id.contains("keyboard") : id.contains("volume") || id.contains("sound") }
    }
    private static func anySlider(near r: CGRect) -> AXUIElement? { sliders(near: r) { $0.contains("controlcenter") } }

    /// Control Center only answers "what's at this point", so look down the panel under its icon.
    private static func sliders(near r: CGRect, _ match: (String) -> Bool) -> AXUIElement? {
        let system = AXUIElementCreateSystemWide()
        for y in stride(from: r.maxY + 20, to: r.maxY + 620, by: 7) {
            var hit: AXUIElement?
            guard AXUIElementCopyElementAtPosition(system, Float(r.midX), Float(y), &hit) == .success, let hit,
                  (AX.attr(hit, kAXRoleAttribute) as String?) == "AXSlider" else { continue }
            let id = ((AX.attr(hit, "AXIdentifier") as String?) ?? "") + " " + ((AX.attr(hit, kAXDescriptionAttribute) as String?) ?? "")
            if match(id.lowercased()) { return hit }
        }
        return nil
    }
}
