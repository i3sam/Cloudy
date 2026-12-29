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
    /// What was asked, so a small model is shown the controls that matter for it.
    var task = ""
    /// The last answer shown on the card, so "send that" or "make it shorter" make sense.
    var lastAnswer: (text: String, at: Date)?
    var confirmRisky: Bool { UserDefaults.standard.object(forKey: "confirmRisky") as? Bool ?? true }

    init(state: AppState, memory: MemoryStore, instant: InstantRunner) {
        self.state = state; self.memory = memory; self.instant = instant
    }

    static let definitions: [[String: Any]] = [
        tool("click", "Click a control by its id from the list, by name (its words, also for things that only appear after an earlier step), or at x,y screenshot pixels.", [
            "id": ["type": "integer"], "name": ["type": "string", "description": "The words on it, when it has no id yet: it is waited for (up to 4 s) and the best match is used. A few telling words are enough."], "x": ["type": "number"], "y": ["type": "number"],
            "double": ["type": "boolean"], "right": ["type": "boolean"], "hold": ["type": "boolean", "description": "Press and hold, on the iPhone."], "modifiers": ["type": "string"]]),
        tool("iphone", "The user's real iPhone, through iPhone Mirroring. do: show (bring it up), open_app (with name; finds it on the iPhone), home, app_switcher. Afterwards click, type_text, scroll and drag work on the iPhone's screen.", [
            "do": ["type": "string", "enum": ["show", "open_app", "home", "app_switcher"]], "name": ["type": "string"]], required: ["do"]),
        tool("drag", "Press at x1,y1, move in a straight line and release at x2,y2 (screenshot pixels): draw shapes and lines, move or resize objects, sliders, select text, drop files. modifiers held while dragging, e.g. \"shift\".", [
            "x1": ["type": "number"], "y1": ["type": "number"], "x2": ["type": "number"], "y2": ["type": "number"], "modifiers": ["type": "string"]],
            required: ["x1", "y1", "x2", "y2"]),
        tool("draw", "One freehand stroke through many points, for curves and sketches with a brush or pencil. points: [x1,y1,x2,y2,…] screenshot pixels, close enough together to follow the shape.", [
            "points": ["type": "array", "items": ["type": "number"], "minItems": 4, "maxItems": 400]], required: ["points"]),
        tool("menu", "Choose from the front app's menu bar, in any app. path: e.g. [\"File\",\"New…\"], or just the item's name to search every menu. A wrong name returns the real ones.", [
            "path": ["type": "array", "items": ["type": "string"], "minItems": 1, "maxItems": 4]], required: ["path"]),
        tool("hover", "Rest the pointer at x,y or on a control, to reveal hidden buttons or tooltips.", [
            "id": ["type": "integer"], "name": ["type": "string"], "x": ["type": "number"], "y": ["type": "number"]]),
        tool("zoom", "Look closely at part of the screen before clicking something small. x,y: centre in screenshot pixels; size: width in pixels (default 320). Keep giving x,y for the full screenshot afterwards.", [
            "x": ["type": "number"], "y": ["type": "number"], "size": ["type": "number"]], required: ["x", "y"]),
        tool("type_text", "Type text. Give the field's id, or its name if it isn't on screen yet, to focus it first. submit=true presses Return after.", [
            "text": ["type": "string"], "id": ["type": "integer"], "name": ["type": "string"], "submit": ["type": "boolean"]], required: ["text"]),
        tool("press_keys", "Press a key or shortcut, e.g. \"return\", \"esc\", \"cmd+l\", \"cmd+shift+t\", \"down\".", [
            "keys": ["type": "string"]], required: ["keys"]),
        tool("scroll", "Scroll the front window, or the area under x,y if given (a sidebar, a chat list). amount: little, page (default), fast, edge (top/bottom).", [
            "direction": ["type": "string", "enum": ["up", "down", "left", "right"]], "x": ["type": "number"], "y": ["type": "number"],
            "amount": ["type": "string", "enum": ["little", "page", "fast", "edge"]]], required: ["direction"]),
        tool("open_app", "Open or switch to an app by name.", ["name": ["type": "string"]], required: ["name"]),
        tool("go_to_tab", "Switch to a tab that is already open in any browser window, by a few words of its title. Works from any app.", ["name": ["type": "string"]], required: ["name"]),
        tool("playback", "Play or pause what is in front (a video, song or player on a page or in an app). It reads the real play/pause button, presses it only if needed and checks that it worked. Never use space or k for this. To play or pause something elsewhere, go_to_tab or open_app first.", ["do": ["type": "string", "enum": ["play", "pause"]]], required: ["do"]),
        tool("open_url", "Open a web address in the browser (new tab).", ["url": ["type": "string"]], required: ["url"]),
        tool("steps", "Do several actions in one go, in order (fastest). Things that only show up along the way are fine: give click and type_text a name instead of an id. Each step has an action (click, iphone, drag, draw, menu, hover, type_text, press_keys, scroll, open_app, go_to_tab, playback, open_url, wait) and that action's fields. Stops at the first step that fails. You get one fresh screen at the end. If you're sure the task will be complete, end with {action: done, summary} to finish in the same call.", [
            "steps": ["type": "array", "minItems": 1, "maxItems": 24, "items": ["type": "object", "properties": [
                "action": ["type": "string", "enum": ["click", "iphone", "drag", "draw", "menu", "hover", "type_text", "press_keys", "scroll", "open_app", "go_to_tab", "playback", "open_url", "wait", "done"]],
                "do": ["type": "string", "enum": ["show", "open_app", "home", "app_switcher", "play", "pause"]], "hold": ["type": "boolean"],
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
        if ["click", "drag", "draw", "menu", "hover", "type_text", "press_keys", "scroll", "playback"].contains(name),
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
        // The iPhone's window jumps when it connects or turns: old positions would tap the wrong thing.
        if snapshot.phone, Phone.isFront, ["click", "drag", "type_text", "scroll"].contains(name), a["x"] != nil || a["x1"] != nil || a["id"] != nil,
           let f = Phone.frame(), !Phone.same(f, snapshot.displayFrame) {
            let wasBatching = batching; batching = false
            defer { batching = wasBatching }
            return await after("Not done: the iPhone's window moved. Here it is now.", least: 0.2, most: 1, success: false)
        }
        if snapshot.phone || Phone.isFront { unlearnable = true }
        switch name {
        case "iphone": return await phone(a["do"] as? String ?? "show", a["name"] as? String ?? "")
        case "click": return await click(a)
        case "drag": return await drag(a)
        case "draw":
            unlearnable = true
            guard let n = a["points"] as? [NSNumber], let p = StrokePath.points(n.map(\.doubleValue)) else { return ToolResult(text: "Give points as [x1,y1,x2,y2,…].", success: false) }
            state.step = "Drawing"
            return await stroke(p.map { snapshot.toScreen(x: $0.x, y: $0.y) }, flags: [], note: "Drew a stroke.")
        case "menu":
            let path = a["path"] as? [String] ?? []
            if path.last?.lowercased() == "new tab", Browser.frontmostIsBrowser { instant.openedTab() }
            return await menu(path)
        case "hover":
            unlearnable = true
            guard let (p, _) = await find(a) else { return missing(a) }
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
            if Playback.isToggle(keys), !AX.focusIsEditable() { proven = []; toggled = true }
            trace.append(.keys(keys))
            if keys.lowercased() == "cmd+v" { typed = true }
            if confirmRisky, case .confirm(let q) = Safety.checkKeys(keys, appName: Self.here(), field: fieldName()), !(await confirm(q)) {
                return ToolResult(text: "The user said no. Don't do that; stop or ask.", success: false)
            }
            guard Keyboard.press(keys) else { return ToolResult(text: "Unknown key “\(keys)”.", success: false) }
            return await after("Pressed \(keys).", least: 0.12, most: 0.7)
        case "scroll":
            unlearnable = true
            let way = a["direction"] as? String ?? "down"
            if Phone.isFront {
                state.step = "Scrolling \(way)"
                let p = number(a, "x").flatMap { x in number(a, "y").map { snapshot.toScreen(x: x, y: $0) } }
                if let p { await moveCursor(to: p) }
                let moved = await Phone.scroll(way, amount: a["amount"] as? String ?? "page", at: p)
                return await after(moved ? "Scrolled \(way)." : "Nothing moved: this is the end, or this part doesn't scroll that way.", least: 0.2, most: 1.2)
            }
            if let x = (a["x"] as? NSNumber)?.doubleValue, let y = (a["y"] as? NSNumber)?.doubleValue { return await wheel(way, a["amount"] as? String, at: snapshot.toScreen(x: x, y: y)) }
            if way == "left" || way == "right" { return await wheel(way, a["amount"] as? String, at: AX.focusedWindowFrame()?.center ?? .zero) }
            let dir: ScrollDirection = (a["direction"] as? String) == "up" ? .up : .down
            let amount = ScrollAmount(rawValue: a["amount"] as? String ?? "page") ?? .page
            state.step = "Scrolling \(dir.rawValue)"
            await withCheckedContinuation { c in instant.scroll(ScrollRequest(direction: dir, amount: amount)) { _, _ in c.resume() } }
            return await after("Scrolled \(dir.rawValue).", least: 0.08, most: 0.5)
        case "open_app":
            let n = a["name"] as? String ?? ""
            if ["iphone", "my iphone", "iphone mirroring"].contains(n.lowercased()) { return await phone("show", "") }
            state.step = "Opening \(n)"
            unlearnable = true
            let out = await withCheckedContinuation { c in instant.execute(.openApp(n.lowercased())) { c.resume(returning: $0) } }
            let (ok, msg) = (out.ok, out.label)
            return await after(ok ? "Opened \(n)." : msg, least: 0.5, most: 2.5, success: ok)
        case "go_to_tab": return await goToTab(a["name"] as? String ?? "")
        case "playback": return await playback(play: a["do"] as? String != "pause")
        case "open_url":
            let u = a["url"] as? String ?? ""
            state.step = "Opening \(URL(string: u)?.host ?? u)"
            trace.append(.url(u))
            // Asked for a new tab: don't go to one that's already open.
            if task.range(of: #"\bnew tab\b"#, options: [.regularExpression, .caseInsensitive]) != nil {
                instant.openURL(u)
                return await after("Opened \(u) in a new tab.", least: 0.7, most: 2.5)
            }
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
            let allowed: Set<String> = ["click", "iphone", "drag", "draw", "menu", "hover", "type_text", "press_keys", "scroll", "open_app", "go_to_tab", "playback", "open_url", "wait"]
            var notes: [String] = []
            var ok = true
            batching = true
            for (i, step) in list.enumerated() {
                let action = step["action"] as? String ?? ""
                if action == "done", ok, i == list.count - 1 {
                    batching = false
                    if let doubt = unproven() {
                        return await after(notes.joined(separator: "\n") + "\nNot finished yet: " + doubt, least: 0.3, most: 1)
                    }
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
        snapshot.task = task
        expected = snapshot.pid; looked = true
        return ToolResult(text: text + "\n\n" + snapshot.text, imageDataURL: snapshot.imageDataURL, success: success)
    }

    /// What this task did, so Cloudy can learn to do it without the AI next time.
    private(set) var trace: [SkillStep] = []
    private(set) var unlearnable = false
    /// Something was typed in this task, so the next button may send it.
    private var typed = false
    /// Play or pause was asked: whether the button has shown that it happened.
    private var proven: Set<Bool> = []
    /// A key that flips play and pause was pressed, so nobody knows which it is now.
    private var toggled = false
    private var doubted = false
    /// The AI has seen the screen again since the task began.
    private var looked = false
    /// This app was already making sound before the task did anything.
    private var soundBefore: [String] = []
    private func unproven() -> String? {
        guard !doubted else { return nil }
        if !looked, Playback.mustRead(task) {
            doubted = true; unlearnable = true
            return "the task asks for a particular one, and only this screen shows which that is. Read it, do what is left, then call done."
        }
        guard toggled || !Playback.asked(task).isSubset(of: proven) else { return nil }
        doubted = true; unlearnable = true
        return "check on this screen that every part of the task really happened (something playing, something paused). Use playback for what is left, then call done."
    }
    func startTrace() { proven = []; toggled = false; doubted = false; looked = false; soundBefore = snapshot.playing; trace = []; unlearnable = false; typed = false; searching = false; expected = snapshot.pid }

    // MARK: - iPhone

    /// The last thing tapped on the iPhone was a search box, so Return there only searches.
    private var searching = false
    private func fieldName() -> String? { Phone.isFront ? (searching ? "Search" : nil) : AX.focusedLabel() }

    func phone(_ what: String, _ name: String) async -> ToolResult {
        unlearnable = true
        state.step = "Opening your iPhone"
        if let problem = await Phone.show() {
            // Nothing the AI can do about this one: tell the user straight away.
            return ToolResult(text: problem, success: false, finished: problem, isQuestion: true)
        }
        searching = false; typed = false
        switch what {
        case "home": state.step = "Home Screen"; await Phone.press(.home); return await after("The iPhone's Home Screen.", least: 0, most: 0.4)
        case "app_switcher": state.step = "App Switcher"; await Phone.press(.switcher); return await after("The iPhone's app switcher.", least: 0, most: 0.4)
        case "open_app":
            guard !name.isEmpty else { return ToolResult(text: "Give the app's name.", success: false) }
            state.step = "Opening \(name)"
            if let problem = await Phone.open(name, moved: { await self.moveCursor(to: $0) }) {
                searching = true
                return await after(problem + ". The iPhone's search is open with that typed in: tap the right one, or try another name.", least: 0, most: 0.3, success: false)
            }
            return await after("Opened \(name) on the iPhone.", least: 0, most: 0.6)
        default: return await after("The iPhone is in front.", least: 0, most: 0)
        }
    }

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

    /// By id or position now, or by name: then it's looked for until it appears, so a whole task can be planned in one go.
    private func find(_ a: [String: Any], field: Bool = false) async -> (CGPoint, ScreenElement?)? {
        var a = a, tabs = !Browser.frontmostIsBrowser
        if batching, let id = number(a, "id").map({ Int($0) }), let old = snapshot.element(id), moved() {
            // The page or app has changed since the AI saw it: go by what the control was called, not by where it was.
            if ["tab", "radio"].contains(old.role), let f = old.element.flatMap(AX.frame), f.width > 2 { return (f.center, old) }
            guard !old.label.isEmpty else { return nil }
            Log.write("screen changed: looking for “\(old.label.prefix(40))” again")
            a = ["name": old.label]; tabs = tabs || ["tab", "radio"].contains(old.role)
        }
        if let t = target(a) { return t }
        guard let name = a["name"] as? String, !name.isEmpty else { return nil }
        state.step = "Looking for “\(name.prefix(30))”"
        let end = Date().addingTimeInterval(4)
        repeat {
            let now = await Perception.snapshot(withImage: false)
            if Task.isCancelled { return nil }
            if let i = NameMatch.best(name, in: now.elements.map { ($0.role, $0.label) }, field: field, inBrowser: !tabs) {
                let el = now.elements[i]
                // A page that's still loading moves things around: go by where it is now.
                try? await Task.sleep(for: .milliseconds(90))
                return ((el.element.flatMap(AX.frame) ?? el.frame).center, el)
            }
            try? await Task.sleep(for: .milliseconds(150))
        } while Date() < end
        return nil
    }
    /// The front app or its page is no longer the one in the last picture.
    private func moved() -> Bool {
        guard NSWorkspace.shared.frontmostApplication?.realPID == snapshot.pid else { return true }
        // Only pages swap everything at once. A document's title changes while you work on it.
        return Browser.frontmostIsBrowser && Place.current() != snapshot.place
    }

    /// To a tab that's already open, wherever it is.
    private func goToTab(_ name: String) async -> ToolResult {
        unlearnable = true
        state.step = "Going to “\(name.prefix(30))”"
        let all = await Task.detached { Awareness.tabs(budgetMs: 600) }.value
        guard let i = Situation.tab(name, in: all.map(\.info)) else {
            return await after("No open tab is called “\(name)”. Open it with open_url instead.", least: 0, most: 0, success: false)
        }
        let t = all[i]
        if (AX.attr(t.window, kAXMinimizedAttribute) as Bool?) == true { AX.set(t.window, kAXMinimizedAttribute, kCFBooleanFalse) }
        AX.perform(t.window, kAXRaiseAction as String)
        if NSWorkspace.shared.frontmostApplication?.realPID != t.app.realPID {
            _ = await withCheckedContinuation { c in AppSwitcher.bringToFront(t.app) { c.resume(returning: $0) } }
            AX.perform(t.window, kAXRaiseAction as String)
        }
        if !t.tab.selected {
            let p = (AX.frame(t.tab.element) ?? t.tab.frame).center
            await moveCursor(to: p)
            state.clickPulse += 1
            if !AX.perform(t.tab.element, kAXPressAction as String) { Mouse.click(at: p) }
        }
        return await after("Went to the tab “\(t.info.title)”.", least: 0.3, most: 1)
    }

    /// Reads the player's button, presses it only if it has to, and checks that it changed.
    private func playback(play: Bool) async -> ToolResult {
        unlearnable = true
        state.step = play ? "Playing" : "Pausing"
        func now() async -> (Playback.Move, [ScreenElement]) {
            let e = await Perception.snapshot(withImage: false).elements
            return (Playback.move(play: play, e.map { ($0.role, $0.label, Double($0.frame.midY)) }), e)
        }
        func finish(_ s: String) async -> ToolResult { proven.insert(play); toggled = false; return await after(s, least: 0, most: 0) }
        let end = Date().addingTimeInterval(6)
        var steady: Date?, presses = 0
        while Date() < end, !Task.isCancelled {
            let (move, els) = await now()
            switch move {
            case .already:
                // A page that's still opening can show “Play” for a moment before it starts by itself.
                if play, presses == 0, !proven.contains(false), soundBefore.contains(NSWorkspace.shared.frontmostApplication?.localizedName ?? "") {
                    return await after("Something was already playing here before you began. If the user asked for something else, click its own play button by name.", least: 0, most: 0)
                }
                if presses > 0 || play || steady.map({ Date().timeIntervalSince($0) > 0.6 }) == true {
                    return await finish(presses > 0 ? (play ? "It's playing now." : "It's paused now.") : (play ? "It was already playing." : "It was already paused."))
                }
                steady = steady ?? Date()
            case .press(let i):
                if play, presses == 0, steady.map({ Date().timeIntervalSince($0) < 0.8 }) ?? true { steady = steady ?? Date(); break }
                guard presses < 2 else { break }
                let el = els[i], p = (el.element.flatMap(AX.frame) ?? el.frame).center
                await moveCursor(to: p)
                state.clickPulse += 1
                // The second try is a real click, in case the page ignored the first.
                if presses > 0 || !(el.element.map { AX.perform($0, kAXPressAction as String) } ?? false) { Mouse.click(at: p) }
                presses += 1
                // Give it time to change its name before thinking it didn't work.
                for _ in 0..<6 {
                    try? await Task.sleep(for: .milliseconds(250))
                    if await now().0 == .already { break }
                }
                continue
            case .notFound: steady = nil
            }
            try? await Task.sleep(for: .milliseconds(150))
        }
        return await after(presses > 0 ? "Pressed it, but the button doesn't show that it \(play ? "plays" : "paused")." : "No play or pause button here. Open the song or video first, or look for the player.", least: 0, most: 0, success: false)
    }

    private func missing(_ a: [String: Any]) -> ToolResult {
        if a["name"] == nil, let id = number(a, "id"), let old = snapshot.element(Int(id)) { return ToolResult(text: "“\(old.label)” is no longer on the screen.", success: false) }
        if let n = a["name"] as? String, !n.isEmpty { return ToolResult(text: "Nothing called “\(n)” appeared.", success: false) }
        return ToolResult(text: "Give a valid id, a name, or x,y.", success: false)
    }

    func click(_ a: [String: Any]) async -> ToolResult {
        guard let (point, el) = await find(a) else { return missing(a) }
        let name = el?.label.isEmpty == false ? el!.label : "here"
        state.step = "Clicking “\(name.prefix(30))”"
        // No id? Look up what's really under that point, so an unlabelled "Send" still asks.
        let label = el?.label.isEmpty == false ? el?.label
            : AX.label(at: point) ?? snapshot.elements.first { $0.element == nil && $0.frame.insetBy(dx: -8, dy: -6).contains(point) }?.label
        if confirmRisky, case .confirm(let q) = Safety.checkClick(label: label, role: el?.role), !(await confirm(q)) {
            return ToolResult(text: "The user said no. Don't click it; stop or ask.", success: false)
        }
        if confirmRisky, case .confirm(let q) = Safety.checkTap(label: label, place: Self.here()), !(await confirm(q)) {
            return ToolResult(text: "The user said no. Don't tap it; stop or ask.", success: false)
        }
        if confirmRisky, typed, case .confirm(let q) = Safety.checkClickAfterTyping(label: label, place: Self.here()), !(await confirm(q)) {
            return ToolResult(text: "The user said no. Don't click it; stop or ask.", success: false)
        }
        await moveCursor(to: point)
        if Phone.isFront {
            state.clickPulse += 1
            searching = label?.lowercased().contains("search") ?? false
            await Phone.tap(point, hold: a["hold"] as? Bool ?? false)
            if a["double"] as? Bool == true { await Phone.tap(point) }
            return await after("Tapped \(name).", least: 0.3, most: 1.5)
        }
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
        let place = await find(a, field: true)
        if place == nil, a["name"] as? String != nil, a["id"] == nil { return missing(a) }
        if let (point, el) = place {
            if confirmRisky, let el, case .confirm(let q) = Safety.checkType(role: el.role == "textfield" ? "AXTextField" : el.role,
                                                                              subrole: el.label.lowercased().contains("password") ? "AXSecureTextField" : nil),
               !(await confirm(q)) {
                return ToolResult(text: "The user said no.", success: false)
            }
            await moveCursor(to: point)
            if Phone.isFront { searching = el?.label.lowercased().contains("search") ?? false; await Phone.tap(point); try? await Task.sleep(for: .milliseconds(450)) }
            else if let ax = el?.element, AX.set(ax, kAXFocusedAttribute, kCFBooleanTrue) {} else { Mouse.click(at: point) }
            state.clickPulse += 1
            try? await Task.sleep(for: .milliseconds(120))
        } else if Provider.current == .ollama, !Phone.isFront, !AX.focusIsEditable() {
            // Small models forget to say where. Typing into nothing would look like success.
            let fields = snapshot.elements.filter { ["textfield", "textarea", "combobox", "search"].contains($0.role) && !$0.label.lowercased().contains("address") }
            guard fields.count == 1 else {
                let list = fields.prefix(12).map { "[\($0.id)] \($0.label)" }.joined(separator: ", ")
                return ToolResult(text: "Nothing was typed: no field is selected. " + (list.isEmpty ? "Click where the text should go first, or call look." : "Call type_text again with the id of the right field: \(list)."), success: false)
            }
            var b = a; b["id"] = fields[0].id
            return await typeText(b)
        }
        state.step = "Typing"
        if Phone.isFront {
            // A passcode or password page has no real fields to check, only the words on it.
            if confirmRisky, snapshot.elements.contains(where: { $0.label.count < 40 && ["passcode", "password"].contains(where: $0.label.lowercased().contains) }), !(await confirm("Type into a password screen on your iPhone?")) {
                return ToolResult(text: "The user said no.", success: false)
            }
            typed = !searching
            await Phone.type(text)
        } else { typed = true; Keyboard.type(text) }
        if a["submit"] as? Bool == true {
            try? await Task.sleep(for: .milliseconds(60))
            if confirmRisky, case .confirm(let q) = Safety.checkKeys("return", appName: Self.here(), field: fieldName()), !(await confirm(q)) {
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
