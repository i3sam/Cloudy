import AppKit
import CloudyCore

struct ToolResult {
    var text: String
    var imageDataURL: String? = nil
    var success = true
    /// Set by `done` / `ask_user`: the task is over, with this message.
    var finished: String? = nil
    var isQuestion = false
}

/// The actions the AI can take. Every action is followed by a fresh look so it can verify.
@MainActor
final class Toolbox {
    let state: AppState
    let memory: MemoryStore
    let instant: InstantRunner
    var snapshot = Snapshot()
    /// Set while the AI has started early (you may still be talking): nothing happens on screen until it opens.
    var gate: Gate?
    var taskStart: Date?
    /// The last answer shown on the card, so "send that" or "make it shorter" make sense.
    var lastAnswer: (text: String, at: Date)?
    var confirmRisky: Bool { UserDefaults.standard.object(forKey: "confirmRisky") as? Bool ?? true }

    init(state: AppState, memory: MemoryStore, instant: InstantRunner) {
        self.state = state; self.memory = memory; self.instant = instant
    }

    static let definitions: [[String: Any]] = [
        tool("click", "Click a control by its id from the list, or at x,y screenshot pixels if it has no id.", [
            "id": ["type": "integer"], "x": ["type": "number"], "y": ["type": "number"],
            "double": ["type": "boolean"], "right": ["type": "boolean"], "modifiers": ["type": "string"]]),
        tool("drag", "Press at x1,y1, move in a straight line and release at x2,y2 (screenshot pixels): draw shapes and lines, move or resize objects, sliders, select text, drop files. modifiers held while dragging, e.g. \"shift\".", [
            "x1": ["type": "number"], "y1": ["type": "number"], "x2": ["type": "number"], "y2": ["type": "number"], "modifiers": ["type": "string"]],
            required: ["x1", "y1", "x2", "y2"]),
        tool("draw", "One freehand stroke through many points, for curves and sketches with a brush or pencil. points: [x1,y1,x2,y2,…] screenshot pixels, close enough together to follow the shape.", [
            "points": ["type": "array", "items": ["type": "number"], "minItems": 4, "maxItems": 400]], required: ["points"]),
        tool("menu", "Choose from the front app's menu bar, in any app. path: e.g. [\"File\",\"New…\"], or just the item's name to search every menu. A wrong name returns the real ones.", [
            "path": ["type": "array", "items": ["type": "string"], "minItems": 1, "maxItems": 4]], required: ["path"]),
        tool("hover", "Rest the pointer at x,y or on a control, to reveal hidden buttons or tooltips.", [
            "id": ["type": "integer"], "x": ["type": "number"], "y": ["type": "number"]]),
        tool("zoom", "Look closely at part of the screen before clicking something small. x,y: centre in screenshot pixels; size: width in pixels (default 320). Keep giving x,y for the full screenshot afterwards.", [
            "x": ["type": "number"], "y": ["type": "number"], "size": ["type": "number"]], required: ["x", "y"]),
        tool("type_text", "Type text. If id is given, focus that field first. submit=true presses Return after.", [
            "text": ["type": "string"], "id": ["type": "integer"], "submit": ["type": "boolean"]], required: ["text"]),
        tool("press_keys", "Press a key or shortcut, e.g. \"return\", \"esc\", \"cmd+l\", \"cmd+shift+t\", \"down\".", [
            "keys": ["type": "string"]], required: ["keys"]),
        tool("scroll", "Scroll the front window, or the area under x,y if given (a sidebar, a chat list). amount: little, page (default), fast, edge (top/bottom).", [
            "direction": ["type": "string", "enum": ["up", "down", "left", "right"]], "x": ["type": "number"], "y": ["type": "number"],
            "amount": ["type": "string", "enum": ["little", "page", "fast", "edge"]]], required: ["direction"]),
        tool("open_app", "Open or switch to an app by name.", ["name": ["type": "string"]], required: ["name"]),
        tool("open_url", "Open a web address in the browser (new tab).", ["url": ["type": "string"]], required: ["url"]),
        tool("steps", "Do several actions in one go, in order (fastest). Each step has an action (click, drag, draw, menu, hover, type_text, press_keys, scroll, open_app, open_url, wait) and that action's fields. Stops at the first step that fails. You get one fresh screen at the end. If you're sure the task will be complete, end with {action: done, summary} to finish in the same call.", [
            "steps": ["type": "array", "minItems": 1, "maxItems": 24, "items": ["type": "object", "properties": [
                "action": ["type": "string", "enum": ["click", "drag", "draw", "menu", "hover", "type_text", "press_keys", "scroll", "open_app", "open_url", "wait", "done"]],
                "id": ["type": "integer"], "x": ["type": "number"], "y": ["type": "number"],
                "text": ["type": "string"], "submit": ["type": "boolean"], "keys": ["type": "string"],
                "direction": ["type": "string", "enum": ["up", "down", "left", "right"]], "amount": ["type": "string", "enum": ["little", "page", "fast", "edge"]],
                "x1": ["type": "number"], "y1": ["type": "number"], "x2": ["type": "number"], "y2": ["type": "number"], "modifiers": ["type": "string"],
                "points": ["type": "array", "items": ["type": "number"]], "path": ["type": "array", "items": ["type": "string"]],
                "name": ["type": "string"], "url": ["type": "string"], "seconds": ["type": "number"], "summary": ["type": "string"],
                "double": ["type": "boolean"], "right": ["type": "boolean"]], "required": ["action"]]]], required: ["steps"]),
        tool("show_text", "Show your answer to the user in a big, readable card on screen and finish. Use it for questions, summaries, explanations, translations and “read this”. title: a few words; text: the answer (light markdown ok).", [
            "title": ["type": "string"], "text": ["type": "string"]], required: ["title", "text"]),
        tool("copy_text", "Put text on the clipboard (e.g. a comment or message the user means by “copy this”).", [
            "text": ["type": "string"]], required: ["text"]),
        tool("set_volume", "Set the Mac's volume, 0-100.", ["level": ["type": "integer"]], required: ["level"]),
        tool("look", "Take a fresh screenshot and control list.", [:]),
        tool("wait", "Wait for something to load (max 5 s).", ["seconds": ["type": "number"]]),
        tool("remember", "Save a lasting fact about the user (preferences, names, accounts).", ["fact": ["type": "string"]], required: ["fact"]),
        tool("ask_user", "Ask the user one short question and stop.", ["question": ["type": "string"]], required: ["question"]),
        tool("done", "Finish. summary: what you did, in under 10 words.", ["summary": ["type": "string"]], required: ["summary"]),
    ]

    private static func tool(_ name: String, _ desc: String, _ props: [String: Any], required: [String] = []) -> [String: Any] {
        ["type": "function", "name": name, "description": desc,
         "inputSchema": ["type": "object", "properties": props, "required": required, "additionalProperties": false]]
    }

    // MARK: - Execute

    func execute(_ name: String, _ a: [String: Any]) async -> ToolResult {
        if let g = gate, !(await g.wait()) { return ToolResult(text: "Cancelled.", success: false) }
        if let t = taskStart { Log.write(String(format: "agent: first action after %.0f ms", Date().timeIntervalSince(t) * 1000)); taskStart = nil }
        Log.write("tool \(name) \(a)")
        // You switched apps while it was thinking: positions from the old screen mean nothing here.
        if ["click", "drag", "draw", "menu", "hover", "type_text", "press_keys", "scroll"].contains(name),
           expected != 0, let now = NSWorkspace.shared.frontmostApplication, now.realPID != expected {
            Log.write("held back: \(now.localizedName ?? "?") came to the front")
            let was = NSRunningApplication(processIdentifier: expected)?.localizedName ?? "the app"
            unlearnable = true
            let wasBatching = batching; batching = false
            defer { batching = wasBatching }
            var r = await after("Not done: \(now.localizedName ?? "another app") came to the front instead of \(was). If the task belongs in \(was), open_app it and carry on from what you see.", least: 0, most: 0, success: false)
            r.success = false
            return r
        }
        switch name {
        case "click": return await click(a)
        case "drag": return await drag(a)
        case "draw":
            unlearnable = true
            guard let n = a["points"] as? [NSNumber], let p = StrokePath.points(n.map(\.doubleValue)) else { return ToolResult(text: "Give points as [x1,y1,x2,y2,…].", success: false) }
            state.step = "Drawing"
            return await stroke(p.map { snapshot.toScreen(x: $0.x, y: $0.y) }, flags: [], note: "Drew a stroke.")
        case "menu": return await menu(a["path"] as? [String] ?? [])
        case "hover":
            unlearnable = true
            guard let (p, _) = target(a) else { return ToolResult(text: "Give a valid id or x,y.", success: false) }
            state.step = "Looking closer"
            await moveCursor(to: p)
            VirtualMouse.hover(at: p)
            return await after("Hovering.", least: 0.25, most: 0.6)
        case "zoom": return await zoom(a)
        case "set_volume":
            let out = await withCheckedContinuation { c in instant.execute(.setVolume((a["level"] as? NSNumber)?.intValue ?? 50)) { c.resume(returning: $0) } }
            return ToolResult(text: out.label, success: out.ok, finished: out.ok ? out.label : nil)
        case "copy_text":
            let t = a["text"] as? String ?? ""
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(t, forType: .string)
            return ToolResult(text: "Copied \(t.count) characters.")
        case "show_text":
            let title = a["title"] as? String ?? ""
            let text = a["text"] as? String ?? ""
            ReaderController.shared?.show(title: title, text: text)
            lastAnswer = (text, Date())
            return ToolResult(text: "Shown.", finished: title.isEmpty ? "Here you go" : title)
        case "type_text": return await typeText(a)
        case "press_keys":
            let keys = (a["keys"] as? String ?? "").replacingOccurrences(of: " ", with: "")
            // A browser shortcut is a visible command: let the cursor do it.
            if AppProfile.frontHasTabs, let i = IntentParser.shortcut(keys) {
                state.step = i.doneLabel
                trace.append(.keys(keys))
            if keys.lowercased() == "cmd+v" { typed = true }
                let out = await withCheckedContinuation { c in instant.execute(i) { c.resume(returning: $0) } }
                return await after(out.label + ".", least: 0.12, most: 0.7, success: out.ok)
            }
            state.step = IntentParser.plain(keys)
            trace.append(.keys(keys))
            if keys.lowercased() == "cmd+v" { typed = true }
            if confirmRisky, case .confirm(let q) = Safety.checkKeys(keys, appName: Self.here(), field: AX.focusedLabel()), !(await confirm(q)) {
                return ToolResult(text: "The user said no. Don't do that; stop or ask.", success: false)
            }
            guard Keyboard.press(keys) else { return ToolResult(text: "Unknown key “\(keys)”.", success: false) }
            return await after("Pressed \(keys).", least: 0.12, most: 0.7)
        case "scroll":
            unlearnable = true
            let way = a["direction"] as? String ?? "down"
            if let x = (a["x"] as? NSNumber)?.doubleValue, let y = (a["y"] as? NSNumber)?.doubleValue { return await wheel(way, a["amount"] as? String, at: snapshot.toScreen(x: x, y: y)) }
            if way == "left" || way == "right" { return await wheel(way, a["amount"] as? String, at: AX.focusedWindowFrame()?.center ?? .zero) }
            let dir: ScrollDirection = (a["direction"] as? String) == "up" ? .up : .down
            let amount = ScrollAmount(rawValue: a["amount"] as? String ?? "page") ?? .page
            state.step = "Scrolling \(dir.rawValue)"
            await withCheckedContinuation { c in instant.scroll(ScrollRequest(direction: dir, amount: amount)) { _, _ in c.resume() } }
            return await after("Scrolled \(dir.rawValue).", least: 0.08, most: 0.5)
        case "open_app":
            let n = a["name"] as? String ?? ""
            state.step = "Opening \(n)"
            unlearnable = true
            let out = await withCheckedContinuation { c in instant.execute(.openApp(n.lowercased())) { c.resume(returning: $0) } }
            let (ok, msg) = (out.ok, out.label)
            return await after(ok ? "Opened \(n)." : msg, least: 0.5, most: 2.5, success: ok)
        case "open_url":
            let u = a["url"] as? String ?? ""
            state.step = "Opening \(URL(string: u)?.host ?? u)"
            trace.append(.url(u))
            let out = await withCheckedContinuation { c in instant.openSite(u) { c.resume(returning: $0) } }
            return await after(out.label + ".", least: 0.7, most: 2.5)
        case "look":
            state.step = "Looking"
            return await after("Here is the screen.", least: 0, most: 0)
        case "wait":
            let s = min(5, max(0.2, a["seconds"] as? Double ?? 1))
            state.step = "Waiting"
            try? await Task.sleep(for: .seconds(s))
            return await after("Waited.", least: 0, most: 0)
        case "remember":
            let f = a["fact"] as? String ?? ""
            memory.remember(f)
            return ToolResult(text: "Saved.")
        case "steps":
            let list = (a["steps"] as? [[String: Any]] ?? []).prefix(24)
            let allowed: Set<String> = ["click", "drag", "draw", "menu", "hover", "type_text", "press_keys", "scroll", "open_app", "open_url", "wait"]
            var notes: [String] = []
            var ok = true
            batching = true
            for (i, step) in list.enumerated() {
                let action = step["action"] as? String ?? ""
                if action == "done", ok, i == list.count - 1 {
                    batching = false
                    try? await Task.sleep(for: .seconds(0.15))
                    return ToolResult(text: notes.joined(separator: "\n") + "\nFinished.", finished: step["summary"] as? String ?? "Done")
                }
                guard allowed.contains(action) else { notes.append("\(i + 1). Unknown action “\(action)”."); ok = false; break }
                let r = await execute(action, step)
                notes.append("\(i + 1). \(r.text)")
                if !r.success { notes.append("Stopped at step \(i + 1)."); ok = false; break }
            }
            batching = false
            return await after(notes.joined(separator: "\n"), least: 0.1, most: 0.8, success: ok)
        case "ask_user":
            let q = a["question"] as? String ?? "What should I do?"
            return ToolResult(text: "Asked.", finished: q, isQuestion: true)
        case "done":
            return ToolResult(text: "Finished.", finished: a["summary"] as? String ?? "Done")
        default:
            return ToolResult(text: "Unknown tool \(name).", success: false)
        }
    }

    /// Settles, then looks again so the model can check what happened.
    /// True while running a `steps` batch: only the last step takes a fresh look.
    private var batching = false

    /// The app this task is working in. Changes only through the task's own actions.
    private var expected: pid_t = 0
    private func stillHere() { expected = NSWorkspace.shared.frontmostApplication?.realPID ?? 0 }

    /// Waits until the screen stops changing (not a fixed pause), then looks.
    func after(_ text: String, least: Double, most: Double, success: Bool = true) async -> ToolResult {
        if batching {
            // Pages and apps need a moment to load; clicks and typing barely any.
            if most > 0 { await Sight.settle(least: min(least, 0.5), most: min(most, least >= 0.5 ? 1.5 : 0.4)) }
            stillHere()
            return ToolResult(text: text, success: success)
        }
        if most > 0 { await Sight.settle(least: least, most: most) }
        snapshot = await Perception.snapshot()
        expected = snapshot.pid
        return ToolResult(text: text + "\n\n" + snapshot.text, imageDataURL: snapshot.imageDataURL, success: success)
    }

    /// What this task did, so Cloudy can learn to do it without the AI next time.
    private(set) var trace: [SkillStep] = []
    private(set) var unlearnable = false
    /// Something was typed in this task, so the next button may send it.
    private var typed = false
    func startTrace() { trace = []; unlearnable = false; typed = false; expected = snapshot.pid }

    // MARK: - Whole-screen actions

    /// Runs a pointer action with Cloudy's own pointer. Apps that only follow the real mouse are found out
    /// once (nothing on screen reacted) and remembered.
    private func act(around area: CGRect, _ body: (_ own: Bool) async -> Bool) async -> Bool {
        let app = AppProfile.frontID
        guard VirtualMouse.enabled else { return await body(false) }
        if let m = VirtualMouse.mode(app) { if m == "own", await body(true) { return true }; return await body(false) }
        guard snapshot.pictureOnly, Sight.allowed else { if await body(true) { return true }; return await body(false) }
        let d = Sight.display(at: area.center), win = AX.focusedWindowFrame()
        func look() async -> ([UInt8]?, [UInt8]?) { (await Sight.thumbnail(d, region: area), await Sight.thumbnail(d, region: win)) }
        func reacted(_ x: ([UInt8]?, [UInt8]?)) async -> Bool {
            for _ in 0..<5 {
                try? await Task.sleep(for: .milliseconds(100))
                let y = await look()
                // The app moved on (new window): that's a reaction too.
                if AX.focusedWindowFrame() != win { return true }
                if (Sight.change(x.0, y.0) ?? 1) > 0.001 || (Sight.change(x.1, y.1) ?? 1) > 0.003 { return true }
            }
            return false
        }
        let before = await look()
        if await body(true) {
            if await reacted(before) { VirtualMouse.setMode("own", app); return true }
            guard !Task.isCancelled else { return false }
        }
        let ok = await body(false)
        if ok, await reacted(before) { VirtualMouse.setMode("real", app) }
        return ok
    }

    private func number(_ a: [String: Any], _ k: String) -> Double? { (a[k] as? NSNumber)?.doubleValue }

    private func drag(_ a: [String: Any]) async -> ToolResult {
        unlearnable = true
        guard let x1 = number(a, "x1"), let y1 = number(a, "y1"), let x2 = number(a, "x2"), let y2 = number(a, "y2") else {
            return ToolResult(text: "Give x1, y1, x2 and y2.", success: false)
        }
        state.step = "Dragging"
        let p = snapshot.toScreen(x: x1, y: y1), q = snapshot.toScreen(x: x2, y: y2)
        // Dropping on the Trash deletes: ask, like any other delete.
        if confirmRisky, let l = AX.label(at: q), l.lowercased() == "trash" || l.lowercased() == "bin", !(await confirm("Move this to the Trash?")) {
            return ToolResult(text: "The user said no. Don't do that.", success: false)
        }
        return await stroke([p, q], flags: Keyboard.flags(a["modifiers"] as? String ?? ""), note: "Dragged.")
    }

    private func stroke(_ path: [CGPoint], flags: CGEventFlags, note: String) async -> ToolResult {
        guard let first = path.first else { return ToolResult(text: "No points.", success: false) }
        let box = path.dropFirst().reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }.insetBy(dx: -30, dy: -30)
        await moveCursor(to: first)
        guard expected == 0 || NSWorkspace.shared.frontmostApplication?.realPID == expected else {
            return ToolResult(text: "Another app came to the front, so nothing was dragged.", success: false)
        }
        let app = AppProfile.frontID, key = "drag:" + app
        let own = VirtualMouse.enabled && VirtualMouse.mode(key) == "own"
        let d = Sight.display(at: box.center), before = await Sight.grey(d, region: box, width: 500)
        let ok = await Stroke.run(path, flags: flags, own: own) { p in
            CompanionModel.shared.follow(p); self.state.cursorPoint = p
        }
        var marked: Bool?
        if ok, before != nil {
            for _ in 0..<6 {
                try? await Task.sleep(for: .milliseconds(90))
                marked = Sight.marked(before, await Sight.grey(d, region: box, width: 500), pressed: first)
                if marked == true { break }
            }
        }
        Log.write("stroke in \(app), \(own ? "own pointer" : "real mouse"): \(ok ? "sent" : "stopped"), left a mark: \(marked.map(String.init) ?? "unknown")")
        if ok, marked == false {
            return await after("NOTHING CHANGED on the screen there: the drag had no visible effect. Don't say it's done. Check the right tool is selected and the start point is on the canvas or object, then try again.", least: 0.05, most: 0.3, success: false)
        }
        return await after(ok ? note : "The stroke was stopped or another app's window was in the way.", least: 0.08, most: 0.5, success: ok)
    }

    private func menu(_ path: [String]) async -> ToolResult {
        let r = await chooseMenu(path)
        return r.success ? await after(r.text, least: 0.2, most: 1.5) : r
    }

    /// Chooses a menu command, asking first when it's a risky one. Doesn't look at the screen afterwards.
    func chooseMenu(_ path: [String]) async -> ToolResult {
        let found = await Task.detached { Menus.find(path) }.value
        guard case .item(let el, let walked, let top) = found else {
            if case .missing(let why) = found { return ToolResult(text: why, success: false) }
            return ToolResult(text: "Not found.", success: false)
        }
        let name = walked.last ?? ""
        guard Menus.enabled(el) else { return ToolResult(text: "“\(walked.joined(separator: " > "))” is greyed out right now.", success: false) }
        state.step = name
        if confirmRisky, case .confirm(let q) = Safety.checkClick(label: name, role: "menuitem"), !(await confirm(q)) {
            return ToolResult(text: "The user said no. Don't choose it; stop or ask.", success: false)
        }
        if let top, top.width > 1 { await moveCursor(to: top.center); state.clickPulse += 1 }
        trace.append(.menu(walked))
        // Off the main thread: a command that opens a dialog can keep the app from answering for seconds.
        guard await Task.detached(operation: { AX.perform(el, kAXPressAction as String) }).value else { return ToolResult(text: "“\(name)” didn't respond.", success: false) }
        Menus.learn(after: 0.6)
        return ToolResult(text: "Chose \(walked.joined(separator: " > ")).")
    }

    private func zoom(_ a: [String: Any]) async -> ToolResult {
        guard let x = number(a, "x"), let y = number(a, "y") else { return ToolResult(text: "Give x and y.", success: false) }
        state.step = "Looking closer"
        let w = min(700, max(80, number(a, "size") ?? 320)) / snapshot.pixelsPerPoint
        let c = snapshot.toScreen(x: x, y: y)
        let area = CGRect(x: c.x - w / 2, y: c.y - w * 0.35, width: w, height: w * 0.7).intersection(snapshot.displayFrame)
        guard area.width > 20, area.height > 20, let img = try? await Sight.picture(display: Sight.display(at: c), region: area, scale: min(4, 1100 / area.width)) else {
            return ToolResult(text: "Couldn't look there.", success: false)
        }
        let seen = await Task.detached { Sight.read(img, covering: area) }.value
        let p = snapshot.toImage(area.origin), q = snapshot.toImage(CGPoint(x: area.maxX, y: area.maxY))
        let list = seen.prefix(60).map { t in let m = snapshot.toImage(t.frame.center); return "“\(t.text.prefix(60))” @\(Int(m.x)),\(Int(m.y))" }.joined(separator: "\n")
        return ToolResult(text: "Close-up of \(Int(p.x)),\(Int(p.y)) to \(Int(q.x)),\(Int(q.y)) in the full screenshot. A spot at fraction (u,v) of this close-up is x = \(Int(p.x)) + u·\(Int(q.x - p.x)), y = \(Int(p.y)) + v·\(Int(q.y - p.y)).\nText here, in full-screenshot pixels:\n\(list)",
                          imageDataURL: Sight.jpeg(img, quality: 0.75))
    }

    private func wheel(_ way: String, _ amount: String?, at p: CGPoint) async -> ToolResult {
        state.step = "Scrolling \(way)"
        await moveCursor(to: p)
        let px = ["little": 200, "fast": 1500, "edge": 6000][amount ?? "page"] ?? 550
        let sign = way == "up" || way == "left" ? -1 : 1
        await Scroller.wheel(across: way == "left" || way == "right" ? sign * px : 0, down: way == "up" || way == "down" ? sign * px : 0, at: p)
        return await after("Scrolled \(way).", least: 0.08, most: 0.5)
    }

    // MARK: - Things already learned

    /// Does a learned request again, without the AI. False if anything isn't exactly where it's expected.
    func replay(_ skill: SkillStore.Skill) async -> Bool {
        for (i, step) in skill.steps.enumerated() {
            if i > 0 { await Sight.settle(least: 0.15, most: 1.2) }
            guard !Task.isCancelled else { return false }
            switch step {
            case .click(let label, _):
                if let (el, r, role) = AXFind.named(label),
                   let now = (AX.attr(el, kAXTitleAttribute) as String?).flatMap({ $0.isEmpty ? nil : $0 }) ?? AX.attr(el, kAXDescriptionAttribute),
                   ScreenMatch.sameControl(now, as: label), Safety.checkClick(label: now, role: role) == .allow {
                    await moveCursor(to: r.center)
                    if !(AX.actions(el).contains(kAXPressAction as String) && AX.perform(el, kAXPressAction as String)) { Mouse.click(at: r.center) }
                } else if let win = AX.focusedWindowFrame(), let seen = await within(1.5, { await Sight.readScreen(Sight.display(at: win.center), region: win) }),
                          AX.focusedWindowFrame() == win, let t = ScreenMatch.find(label, in: seen) {
                    await moveCursor(to: t.frame.center)
                    Mouse.click(at: t.frame.center)
                } else { return false }
                state.clickPulse += 1
            case .menu(let path):
                guard case .item(let el, let walked, let top) = Menus.find(path), walked == path, Menus.enabled(el) else { return false }
                if let top { await moveCursor(to: top.center); state.clickPulse += 1 }
                guard AX.perform(el, kAXPressAction as String) else { return false }
            case .keys(let k):
                if AppProfile.frontHasTabs, let i = IntentParser.shortcut(k) {
                    guard await withCheckedContinuation({ c in instant.execute(i) { c.resume(returning: $0.ok) } }) else { return false }
                } else if !Keyboard.press(k) { return false }
            case .url(let u):
                guard await withCheckedContinuation({ c in instant.openSite(u) { c.resume(returning: $0.ok) } }) else { return false }
            }
        }
        return true
    }

    /// The app, window and page in front this instant (the last snapshot can be from before a switch).
    static func here() -> String { Place.current() }

    // MARK: - Click & type

    private func target(_ a: [String: Any]) -> (CGPoint, ScreenElement?)? {
        if let id = (a["id"] as? Int) ?? (a["id"] as? Double).map(Int.init), let el = snapshot.element(id) {
            return (el.frame.center, el)
        }
        if let x = number(a, "x"), let y = number(a, "y") { return (snapshot.toScreen(x: x, y: y), nil) }
        return nil
    }

    func click(_ a: [String: Any]) async -> ToolResult {
        guard let (point, el) = target(a) else { return ToolResult(text: "Give a valid id or x,y.", success: false) }
        let name = el?.label.isEmpty == false ? el!.label : "here"
        state.step = "Clicking “\(name.prefix(30))”"
        // No id? Look up what's really under that point, so an unlabelled "Send" still asks.
        let label = el?.label.isEmpty == false ? el?.label
            : AX.label(at: point) ?? snapshot.elements.first { $0.element == nil && $0.frame.insetBy(dx: -8, dy: -6).contains(point) }?.label
        if confirmRisky, case .confirm(let q) = Safety.checkClick(label: label, role: el?.role), !(await confirm(q)) {
            return ToolResult(text: "The user said no. Don't click it; stop or ask.", success: false)
        }
        if confirmRisky, typed, case .confirm(let q) = Safety.checkClickAfterTyping(label: label, place: Self.here()), !(await confirm(q)) {
            return ToolResult(text: "The user said no. Don't click it; stop or ask.", success: false)
        }
        await moveCursor(to: point)
        let double = a["double"] as? Bool ?? false, right = a["right"] as? Bool ?? false
        let flags = Keyboard.flags(a["modifiers"] as? String ?? "")
        if let el, !el.label.isEmpty, !double, !right, flags.isEmpty { trace.append(.click(label: el.label, role: el.role)) } else { unlearnable = true }
        var pressed = false
        if let el, let ax = el.element, flags.isEmpty, !double, !right, ["button", "link", "checkbox", "radio", "menuitem", "tab", "popup", "menubutton"].contains(el.role),
           AX.actions(ax).contains(kAXPressAction as String) {
            pressed = AX.perform(ax, kAXPressAction as String)
        }
        state.clickPulse += 1
        if !pressed {
            _ = await act(around: CGRect(x: point.x - 150, y: point.y - 110, width: 300, height: 220)) { own in
                Mouse.click(at: point, right: right, count: double ? 2 : 1, flags: flags, own: own); return true
            }
        }
        return await after("Clicked \(name).", least: 0.12, most: 0.9)
    }

    func typeText(_ a: [String: Any]) async -> ToolResult {
        unlearnable = true
        var text = a["text"] as? String ?? ""
        // A line break can send a message by itself: only `submit` may do that, and it asks first.
        while text.hasSuffix("\n") { text.removeLast() }
        if Safety.isMessaging(Self.here()) { text = text.replacingOccurrences(of: "\n", with: " ") }
        if let (point, el) = target(a) {
            if confirmRisky, let el, case .confirm(let q) = Safety.checkType(role: el.role == "textfield" ? "AXTextField" : el.role,
                                                                              subrole: el.label.lowercased().contains("password") ? "AXSecureTextField" : nil),
               !(await confirm(q)) {
                return ToolResult(text: "The user said no.", success: false)
            }
            await moveCursor(to: point)
            if let ax = el?.element, AX.set(ax, kAXFocusedAttribute, kCFBooleanTrue) {} else { Mouse.click(at: point) }
            state.clickPulse += 1
            try? await Task.sleep(for: .milliseconds(120))
        }
        state.step = "Typing"
        typed = true
        Keyboard.type(text)
        if a["submit"] as? Bool == true {
            try? await Task.sleep(for: .milliseconds(60))
            if confirmRisky, case .confirm(let q) = Safety.checkKeys("return", appName: Self.here(), field: AX.focusedLabel()), !(await confirm(q)) {
                return await after("Typed, but the user said not to send.", least: 0.1, most: 0.1)
            }
            Keyboard.press("return")
        }
        return await after("Typed “\(text.prefix(40))”.", least: 0.12, most: 0.6)
    }

    func moveCursor(to p: CGPoint) async {
        let time = state.cursorVisible ? CompanionModel.shared.flightTime(to: p) : 0
        state.cursorAtHome = false
        state.cursorAnimate = true
        state.cursorMood = .focus
        state.cursorPoint = p
        try? await Task.sleep(for: .milliseconds(Int(time * 1000)))
    }

    // MARK: - Confirm

    func confirm(_ question: String) async -> Bool {
        unlearnable = true
        return await withCheckedContinuation { c in
            state.confirmQuestion = question
            state.phase = .confirm
            state.cursorMood = .wide
            state.confirmHandler = { [weak self] ok in
                self?.state.confirmHandler = nil
                self?.state.phase = .working
                self?.state.cursorMood = .think
                c.resume(returning: ok)
            }
        }
    }
}

/// Holds the AI's actions until we know you've finished talking: opens (go) or aborts (drop).
@MainActor
final class Gate {
    private var result: Bool?
    private var waiters: [CheckedContinuation<Bool, Never>] = []
    func open() { settle(true) }
    func abort() { settle(false) }
    func wait() async -> Bool {
        if let r = result { return r }
        return await withCheckedContinuation { waiters.append($0) }
    }
    private func settle(_ r: Bool) {
        guard result == nil else { return }
        result = r
        waiters.forEach { $0.resume(returning: r) }
        waiters = []
    }
}
