import AppKit
import CloudyCore

/// Routes every request: instant command → local, everything else → the agent.
@MainActor
final class Controller {
    let state: AppState
    let memory: MemoryStore
    let skills: SkillStore
    /// The learned thing just done, so "no, wrong" can unlearn it.
    private var lastSkill: (skill: SkillStore.Skill, at: Date)?
    private var lastHint = Date.distantPast
    let voice = Voice()
    lazy var instant = InstantRunner(state: state)
    lazy var toolbox = Toolbox(state: state, memory: memory, instant: instant)
    lazy var codex = CodexBrain(state: state)
    private var apiBrain: APIBrain?
    private var agentTask: Task<Void, Never>?
    private var lastTaskEnded = Date.distantPast
    /// An AI run started before you finished talking; its actions wait for your last word.
    private var early: (text: String, gate: Gate, start: Date)?
    var earlyStart: Bool { UserDefaults.standard.object(forKey: "earlyStart") as? Bool ?? true }

    var requireWake: Bool { UserDefaults.standard.object(forKey: "requireWake") as? Bool ?? true }

    var brain: Brain {
        let p = Provider.current
        if p == .chatgpt { return codex }
        if apiBrain?.provider != p { apiBrain = APIBrain(provider: p) }
        return apiBrain!
    }

    init(state: AppState) {
        self.state = state
        memory = MemoryStore(directory: CodexInstaller.supportDir)
        skills = SkillStore(directory: CodexInstaller.supportDir)
        voice.onPartial = { [weak self] t in self?.heard(t) }
        voice.onUtterance = { [weak self] t in self?.handle(t, typed: false) }
        voice.onPause = { [weak self] t in self?.paused(t) }
        voice.onLevel = { [weak self] l in self?.state.micLevel = l }
        voice.onError = { [weak self] e in self?.state.brainStatus = e; Log.write("voice: \(e)") }
    }

    func start() {
        AppIndex.shared.refresh()
        // Warm up the accessibility paths so the very first command is as fast as the rest.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { _ = AXFind.dockIcon(for: "Finder"); _ = AX.focusedWindowFrame() }
        Sight.warmUp()
        let locked = (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
        if state.listeningEnabled, !locked { voice.start() }
        Task { if Provider.current == .chatgpt { await codex.prepare() } else { state.brainStatus = "Ready"; state.signedIn = true } }
    }

    func setListening(_ on: Bool) {
        state.listeningEnabled = on
        UserDefaults.standard.set(on, forKey: "listening")
        if on { voice.start(); if state.phase == .muted { state.phase = .idle } }
        else { dropEarly(); voice.stop(); if state.phase == .idle || state.phase == .hearing { state.phase = .muted } }
    }

    /// Mac locked: stop acting and stop listening. Unlocked: back to how you left it.
    func screenLocked(_ locked: Bool) {
        if locked {
            if state.phase == .working || state.phase == .confirm { stopEverything() } else { dropEarly() }
            voice.stop()
        } else if state.listeningEnabled { voice.start() }
        Log.write(locked ? "locked: not listening" : "unlocked")
    }

    // MARK: - Hearing

    private func heard(_ t: String) {
        guard [.idle, .hearing, .done, .problem, .muted].contains(state.phase) else { return }
        // Only show the live transcript if it's addressed to us or looks like a command.
        let (woke, _) = Wake.split(t)
        if woke || IntentParser.isScreenCommand(t) || (inFollowUp && IntentParser.looksLikeRequest(t)) {
            state.transcript = ""
            state.phase = .hearing
            state.cursorMood = .listen
        }
    }

    /// You paused mid-sentence: start the AI looking and thinking now, but hold every action
    /// until the sentence is final. If you keep talking, the early run is dropped.
    private func paused(_ raw: String) {
        guard earlyStart, [.idle, .hearing, .done, .problem].contains(state.phase) else { return }
        let (woke, heard) = Wake.split(raw)
        let text = inContext(heard)
        if let intents = IntentParser.parse(text) {
            // "Open my notifications" isn't an app: get the AI going while we look for it on screen.
            guard intents.count == 1, case .openApp(let name) = intents[0], AppIndex.shared.running(name) == nil,
                  AppIndex.shared.find(name) == nil, IntentParser.siteURL(name) == nil, KnownFolder.match(name) == nil else { return }
        } else {
            guard isForUs(text, woke: woke) else { return }
        }
        // It's in the app's menus: no AI needed.
        if Menus.match(text) != nil { return }
        if early?.text == text { return }
        dropEarly()
        let g = Gate()
        early = (text, g, Date())
        Log.write("early start: \(text)")
        runAgent(text, gate: g)
    }

    private func dropEarly() {
        guard let e = early else { return }
        early = nil
        e.gate.abort()
        brain.cancel()
        agentTask?.cancel(); agentTask = nil
    }

    /// A conversation: for 45 s after any command, follow-ups ("send it", "paste the text") need no “Cloudy”.
    /// Said to Cloudy: by name, or (right after a command) something that sounds like a request. Room talk isn't.
    private func isForUs(_ text: String, woke: Bool) -> Bool {
        if woke || !requireWake { return text.split(separator: " ").count >= 2 }
        // "Click create new", "make a new canvas": clearly for the computer, at any time.
        if IntentParser.isScreenCommand(text) { return true }
        return inFollowUp && IntentParser.looksLikeRequest(text)
    }

    private var inFollowUp: Bool { Date().timeIntervalSince(lastTaskEnded) < 45 }

    // MARK: - Handling

    func handle(_ raw: String, typed: Bool) {
        let (woke, heard) = Wake.split(raw)
        let text = inContext(heard)

        // The AI already started on exactly these words: let it act now.
        if let e = early {
            if !typed && e.text == text && IntentParser.parse(text) == nil {
                early = nil
                Log.write(String(format: "early start hit (%.0f ms head start)", Date().timeIntervalSince(e.start) * 1000))
                showWorking(text)
                e.gate.open()
                return
            }
            // An "open …" we couldn't place: runInstant keeps this run as its backup.
            if typed || e.text != text { Log.write("early start dropped"); dropEarly() }
        }
        let lower = text.lowercased().replacingOccurrences(of: "’", with: "'").trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))

        // Confirmation answers
        if state.phase == .confirm, let h = state.confirmHandler {
            switch Answer.of(lower) {
            case .yes?: h(true)
            case .no?: h(false)
            case nil: break
            }
            return
        }

        // The reader card: "close", "got it", "thanks" put it away.
        if let r = ReaderController.shared, r.isShowing {
            if Answer.dismiss.contains(lower) { r.hide(); return }
            // A new request replaces the card; talk in the room leaves it up.
            if typed || IntentParser.parse(text) != nil || isForUs(text, woke: woke) { r.hide() }
        }

        if Answer.isStop(lower) {
            stopEverything(); return
        }

        // "No, wrong one" right after something learned: unlearn it.
        if let l = lastSkill, Date().timeIntervalSince(l.at) < 20, Answer.of(lower) == .no || ["wrong", "wrong one", "not that", "not that one", "undo", "undo that"].contains(lower) {
            skills.forget(l.skill); lastSkill = nil
            Log.write("forgot: \(l.skill.request)")
            if !lower.hasPrefix("undo") { state.flashDone("Okay, forgot that"); return }
        }
        // Something it has learned to do in this app or site: no AI needed.
        if skills.knows(text), state.phase != .working {
            let place = Self.skillPlace()
            if let s = skills.find(text, place: place), typed || isForUs(text, woke: woke) || IntentParser.parse(text) != nil {
                if let l = lastSkill, l.skill.request == s.request, Date().timeIntervalSince(l.at) < 12 {
                    // Asked again straight away: it didn't do what you wanted.
                    skills.forget(s); lastSkill = nil
                } else { runSkill(s, said: text); return }
            }
        }

        if let intents = IntentParser.parse(text) {
            if intents == [.stop] { stopEverything(); return }
            // You've moved on: a new command cancels an AI task that's still running.
            if state.phase == .working { cancelAgent() }
            runInstant(intents, said: text)
            return
        }

        if state.phase == .working {
            // Overheard chatter can't interrupt a task, but a new request to Cloudy replaces it.
            guard typed || woke else { return }
            cancelAgent()
        }

        // A command from the front app's own menus ("deselect", "show the rulers"): instant, in any app.
        // Several words that are exactly a command here can't be room talk.
        if typed || woke || text.split(separator: " ").count > 1, let path = Menus.match(text) { runMenu(path, said: text); return }

        guard typed || isForUs(text, woke: woke) else {
            if state.phase == .hearing { returnToIdle() }
            // It sounded like a request but wasn't clearly for Cloudy: say so instead of silently ignoring it.
            if IntentParser.looksLikeRequest(text), Date().timeIntervalSince(lastHint) > 90, [.idle, .done].contains(state.phase) {
                lastHint = Date()
                state.showProblem("For me? Start with “Cloudy”")
            }
            return
        }
        runAgent(text)
    }

    private func returnToIdle() {
        state.phase = state.listeningEnabled ? .idle : .muted
        state.transcript = ""
        state.cursorGoHome()
    }

    // MARK: - Learned

    private static func skillPlace() -> String {
        let p = Place.current().components(separatedBy: " — ")
        return SkillStore.place(app: p.first ?? "", url: p.last.flatMap { $0.hasPrefix("http") ? $0 : nil })
    }

    private func runSkill(_ s: SkillStore.Skill, said: String) {
        dropEarly()
        let t0 = Date()
        showWorking(said)
        state.step = said.prefix(1).uppercased() + said.dropFirst()
        toolbox.gate = nil
        agentTask = Task {
            let ok = await toolbox.replay(s)
            guard !Task.isCancelled else { return }
            Log.write(String(format: "learned “%@” → %@ in %.0f ms", s.request, ok ? "done" : "not found, asking the AI", Date().timeIntervalSince(t0) * 1000))
            guard ok else { runAgent(said); return }
            skills.used(s)
            lastSkill = (s, Date()); lastTaskEnded = Date(); state.taskStart = nil
            state.flashDone("Done")
            memory.log(.init(request: said, outcome: "Done", seconds: Date().timeIntervalSince(t0), place: Place.current()))
        }
    }

    /// Chooses a menu command directly. Asks the AI only if the command isn't there after all.
    private func runMenu(_ path: [String], said: String) {
        dropEarly()
        let t0 = Date(), place = Place.current()
        showWorking(said)
        state.step = path.last ?? ""
        toolbox.gate = nil
        agentTask = Task {
            let r = await toolbox.chooseMenu(path)
            guard !Task.isCancelled else { return }
            Log.write(String(format: "menu “%@” → %@ in %.0f ms", said, r.text, Date().timeIntervalSince(t0) * 1000))
            lastTaskEnded = Date(); state.taskStart = nil
            let name = (path.last ?? "").replacingOccurrences(of: "…", with: "").replacingOccurrences(of: "...", with: "")
            if r.success { state.flashDone(name) }
            else if r.text.contains("greyed out") { state.showProblem("“\(name)” isn't available right now") }
            else if r.text.hasPrefix("The user said no") { state.flashDone("Okay, I didn't") }
            else if let other = SpokenMenu.opposite(of: name), case .item = Menus.find(path.dropLast() + [other]) { state.flashDone("Already done") }
            else { Menus.learn(); runAgent(said); return }
            memory.log(.init(request: said, outcome: r.text, seconds: Date().timeIntervalSince(t0), place: place))
        }
    }

    // MARK: - Instant

    /// The last instant command, so "put it to a hundred" after "volume up" still means the volume.
    private var lastIntent: (intent: Intent, at: Date)?
    private func inContext(_ text: String) -> String {
        guard let l = lastIntent, Date().timeIntervalSince(l.at) < 60 else { return text }
        return IntentParser.continuing(text, after: l.intent)
    }

    func runInstant(_ intents: [Intent], said: String) {
        lastIntent = intents.last.map { ($0, Date()) }
        let t0 = Date()
        let place = Task.detached { Place.current() }
        state.transcript = said
        // The slider takes a second: say what's happening, not the last result.
        switch intents.last {
        case .volumeUp, .volumeDown, .setVolume, .changeVolume: state.phase = .working; state.step = "Volume"; state.taskStart = t0
        case .brightness: state.phase = .working; state.step = "Brightness"; state.taskStart = t0
        default: break
        }
        instant.run(intents) { [weak self] out in
            guard let self else { return }
            Log.write(String(format: "instant %@ → %@ in %.0f ms%@", said, out.label, Date().timeIntervalSince(t0) * 1000, out.needsAI ? " → AI" : ""))
            if out.needsAI, let path = Menus.match(said) { self.runMenu(path, said: said); return }
            if out.needsAI {
                // Couldn't do it locally: the AI looks at the screen and figures it out.
                if let e = self.early, e.text == said {
                    self.early = nil
                    Log.write(String(format: "early start hit (%.0f ms head start)", Date().timeIntervalSince(e.start) * 1000))
                    self.showWorking(said)
                    e.gate.open()
                } else { self.runAgent(said) }
                return
            }
            self.dropEarly()
            self.lastTaskEnded = Date()
            if out.ok { self.state.flashDone(out.label) } else { self.state.showProblem(out.label) }
            Task { self.memory.log(.init(request: said, outcome: out.label, seconds: Date().timeIntervalSince(t0), place: await place.value)) }
        }
    }

    // MARK: - Agent

    private func showWorking(_ text: String) {
        lastIntent = nil
        state.transcript = text
        state.phase = .working
        state.step = "Thinking"
        state.taskStart = Date()
        state.cursorMood = .think
    }

    /// With a gate, the run starts quietly (you're still talking) and acts only once the gate opens.
    func runAgent(_ text: String, gate: Gate? = nil) {
        agentTask?.cancel()
        // Without Screen Recording it would be working blind: ask for it instead.
        guard Sight.allowed else {
            dropEarly()
            if gate == nil { state.showProblem("Let me see your screen first: turn on Screen Recording"); Permission.screen.request() }
            return
        }
        if gate == nil { dropEarly(); showWorking(text); state.step = "Looking" }
        toolbox.gate = gate
        let start = Date()
        agentTask = Task {
            let snap = await Perception.snapshot()
            guard !Task.isCancelled else { return }
            Log.write(String(format: "agent: snapshot %.0f ms, %d controls", Date().timeIntervalSince(start) * 1000, snap.elements.count))
            toolbox.snapshot = snap
            toolbox.taskStart = start
            toolbox.startTrace()
            let skillPlace = SkillStore.place(app: snap.appName, url: snap.url)
            let guide = AppGuide.text(app: snap.appName, url: snap.url).map { "How this app works (advice; the screen decides):\n" + $0 } ?? ""
            let place = snap.place
            if gate == nil { state.step = "Thinking" }
            let facts = memory.relevant(to: text + " " + skillPlace.replacingOccurrences(of: ".", with: " ")).map(\.text)
            // Short-term memory: what you asked in the last 10 minutes, so “close it” / “that one” make sense.
            // What you copied, when the request is about it ("paste it", "send the text").
            let clip = Self.clipboardContext(for: text, history: memory.history)
            let recent = memory.history.prefix(8).filter { Date().timeIntervalSince($0.at) < 600 }.reversed()
                .map { "\(Self.ago($0.at))" + ($0.place.map { " (was in \($0))" } ?? "") + ": “\($0.request)” → \($0.outcome.prefix(80))" }
            let answer = toolbox.lastAnswer.flatMap { Date().timeIntervalSince($0.at) < 300 ? "The last answer you showed: “\($0.text.prefix(600))”" : nil } ?? ""
            do {
                let (msg, question) = try await brain.run(task: text, context: [AgentPrompt.context(memory: facts, recent: Array(recent)), guide, clip, answer].filter { !$0.isEmpty }.joined(separator: "\n\n"), snapshot: snap, toolbox: toolbox)
                if let gate, !(await gate.wait()) { return }
                guard !Task.isCancelled else { return }
                lastTaskEnded = Date()
                if question { state.showProblem(msg) } else {
                    state.flashDone(clean(msg))
                    if !toolbox.unlearnable, skills.learn(text, place: skillPlace, steps: toolbox.trace) { Log.write("learned: \(text) in \(skillPlace)") }
                }
                memory.log(.init(request: text, outcome: msg, seconds: Date().timeIntervalSince(start), place: place))
            } catch is CancellationError {
            } catch {
                if let gate, !(await gate.wait()) { return }
                guard !Task.isCancelled else { return }
                Log.write("agent error: \(error)")
                state.showProblem(error.localizedDescription)
                memory.log(.init(request: text, outcome: "Error: \(error.localizedDescription)", seconds: Date().timeIntervalSince(start), place: place))
            }
            state.taskStart = nil
        }
    }

    /// Test hook only (see main.swift): one tool, no AI. Leaves the result and the picture next to the log.
    func debugTool(_ name: String, _ args: [String: Any]) async {
        toolbox.gate = nil
        if name == "look" || toolbox.snapshot.pid != NSWorkspace.shared.frontmostApplication?.realPID { toolbox.snapshot = await Perception.snapshot() }
        toolbox.startTrace()
        if name == "axstate", let pid = AX.frontApp?.realPID {
            var v: CFTypeRef?
            Log.write("ax: " + [kAXRoleAttribute, kAXWindowsAttribute, kAXFocusedWindowAttribute, kAXMenuBarAttribute, kAXChildrenAttribute].map { "\($0)=\(AXUIElementCopyAttributeValue(AX.app(pid), $0 as CFString, &v).rawValue)" }.joined(separator: " "))
        }
        let r = name == "menus" ? ToolResult(text: Menus.known.joined(separator: "\n")) : await toolbox.execute(name, args)
        let dir = Log.url.deletingLastPathComponent()
        if let u = r.imageDataURL, let c = u.firstIndex(of: ","), let d = Data(base64Encoded: String(u[u.index(after: c)...])) { try? d.write(to: dir.appendingPathComponent("tool.jpg")) }
        let out: [String: Any] = ["name": name, "ok": r.success, "text": r.text, "at": Date().timeIntervalSince1970]
        try? JSONSerialization.data(withJSONObject: out).write(to: dir.appendingPathComponent("tool.json"))
        state.cursorGoHome()
    }

    /// Only shared with the AI when you just copied something or the request is about pasting/sending it.
    private static func clipboardContext(for request: String, history: [MemoryStore.Task]) -> String {
        guard let clip = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !clip.isEmpty else { return "" }
        let r = request.lowercased()
        let copiedRecently = history.prefix(6).contains { Date().timeIntervalSince($0.at) < 600 && $0.request.lowercased().contains("copy") }
        let aboutIt = ["paste", "clipboard", "copied", "the text", "send it", "send that", "send this", "it here"].contains { r.contains($0) }
        guard copiedRecently || aboutIt else { return "" }
        return "Clipboard (what the user copied): “\(clip.prefix(600))”. To put it somewhere, click the field and press cmd+v."
    }

    private static func ago(_ d: Date) -> String {
        let s = Int(Date().timeIntervalSince(d))
        return s < 60 ? "\(s)s ago" : "\(s / 60) min ago"
    }

    private func clean(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.count > 90 ? String(t.prefix(88)) + "…" : t
    }

    private func cancelAgent() {
        brain.cancel()
        agentTask?.cancel(); agentTask = nil
        state.taskStart = nil
        state.phase = state.listeningEnabled ? .idle : .muted
    }

    func stopEverything() {
        dropEarly()
        Scroller.shared.stop()
        brain.cancel()
        agentTask?.cancel(); agentTask = nil
        state.confirmHandler?(false)
        state.taskStart = nil
        state.flashDone("Stopped")
    }
}

/// Spoken answers, so everything works hands-free.
enum Answer {
    case yes, no
    static let yesWords: Set<String> = ["yes", "yeah", "yep", "yup", "sure", "ok", "okay", "do it", "go ahead", "confirm", "allow", "allow it",
                                   "send it", "send", "yes please", "yes allow", "approve", "go for it", "quit it", "close it", "yes do it", "correct"]
    static let noWords: Set<String> = ["no", "nope", "nah", "cancel", "cancel it", "don't", "do not", "stop", "never mind", "nevermind", "deny",
                                  "don't allow", "dont allow", "don't send", "don't send it", "dont send it", "no thanks", "keep it", "leave it",
                                  "wait", "hold on", "no don't"]
    static let dismiss: Set<String> = ["close", "close it", "close this", "dismiss", "hide", "hide it", "ok", "okay", "got it", "thanks",
                                       "thank you", "done", "cool", "nice", "great"]

    static func of(_ s: String) -> Answer? {
        if yesWords.contains(s) { return .yes }
        if noWords.contains(s) { return .no }
        // "yes allow it", "no cancel that"
        if let w = s.split(separator: " ").first.map(String.init) {
            // Only a short answer is a yes: "okay so I was saying…" is just talk.
            if ["yes", "yeah", "yep", "allow", "sure", "okay", "ok"].contains(w), s.split(separator: " ").count <= 3 { return .yes }
            if ["no", "nope", "cancel", "deny", "don't", "dont", "wait"].contains(w) { return .no }
        }
        return nil
    }

    /// "stop", "wait don't send it", "cancel this", "hold on".
    static func isStop(_ s: String) -> Bool {
        if ["stop", "cancel", "stop it", "never mind", "nevermind", "abort", "stop stop", "wait", "hold on", "cancel this",
            "cancel that", "stop that", "don't send it", "don't send", "dont send it"].contains(s) { return true }
        return s.range(of: #"^(wait|hold on|stop|cancel)\b.*\bdon'?t (send|post|submit)\b|^(wait|hold on|cancel|stop)[ ,.]+(cancel|stop)\b"#, options: .regularExpression) != nil
    }
}
