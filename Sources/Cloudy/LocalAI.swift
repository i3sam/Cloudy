import CloudyCore
import Foundation
import Metal

/// Models that run on this Mac through Ollama. Picks the best one this Mac can run while you keep working on it,
/// downloads it, and gets out of the way when your other apps need the memory.
@MainActor @Observable
final class LocalAI {
    static let shared = LocalAI()
    static let machine: Machine = {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        var chip = [CChar](repeating: 0, count: max(1, size))
        sysctlbyname("machdep.cpu.brand_string", &chip, &size, nil, 0)
        let memory = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
        let gpu = MTLCreateSystemDefaultDevice().map { Double($0.recommendedMaxWorkingSetSize) / 1_073_741_824 } ?? memory * 0.66
        // For checking the settings page: `-pretendMac "Apple M5 Max,128"`.
        let p = (UserDefaults.standard.string(forKey: "pretendMac") ?? "").split(separator: ",").map(String.init)
        if p.count == 2, let gb = Double(p[1]) { return Machine(chip: p[0], memoryGB: gb, gpuGB: gb * (gb > 36 ? 0.75 : 0.67)) }
        return Machine(chip: String(cString: chip), memoryGB: memory.rounded(), gpuGB: gpu)
    }()
    nonisolated static let server = "http://127.0.0.1:11434"

    enum Status: Equatable {
        case checking, notRunning, noModel, downloading(Double), ready(String), failed(String)
    }
    private(set) var status = Status.checking
    /// Everything Ollama has on this Mac.
    private(set) var onThisMac: [String] = []
    private(set) var pullingID: String?
    /// Told when the model has to be loaded first, which takes a while.
    var onWaking: (() -> Void)?
    private var busy = 0
    private var pressure: DispatchSourceMemoryPressure?
    private var loaded: String?

    private init() {
        // Your apps come first: when the Mac runs short of memory, the model leaves it.
        let p = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        p.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.makeRoom() } }
        p.resume()
        pressure = p
    }

    private func makeRoom() {
        guard busy == 0, let m = loaded else { return }
        loaded = nil; cached = nil
        Log.write("local: memory is short, unloading \(m)")
        Task { _ = try? await Self.post("/api/generate", ["model": m, "keep_alive": 0], timeout: 10) }
    }

    /// Memory that could be used right now without pushing your apps out.
    nonisolated static func freeGB() -> Double {
        var s = vm_statistics64()
        var n = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let ok = withUnsafeMutablePointer(to: &s) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &n) } }
        guard ok == KERN_SUCCESS else { return .infinity }
        return Double(UInt64(s.free_count) + UInt64(s.inactive_count) + UInt64(s.purgeable_count)) * Double(getpagesize()) / 1_073_741_824
    }
    private var pulling: Task<Void, Never>?
    private var cached: (name: String, chosen: String)?

    var chosen: String { UserDefaults.standard.string(forKey: "model.ollama") ?? "" }

    /// The model to use. Throws a message the user can act on when there isn't one.
    func model() async throws -> String {
        // Loaded already: keep it. Otherwise look again, since how much memory is free changes all the time.
        if let cached, cached.chosen == chosen, !chosen.isEmpty || loaded == cached.name { return cached.name }
        guard let installed = await installed() else {
            status = .notRunning
            throw RPCError(message: "Ollama isn't running. Open it, or get it from ollama.com")
        }
        if !chosen.isEmpty {
            guard installed.contains(where: { $0 == chosen || $0 == chosen + ":latest" }) else {
                throw RPCError(message: "\(chosen) isn't on this Mac. Choose another model in Settings → AI")
            }
            let can = await abilities(chosen)
            guard can.contains("tools"), can.contains("vision") else {
                throw RPCError(message: "\(chosen) can't \(can.contains("tools") ? "see the screen" : "control apps"). Choose another model in Settings → AI")
            }
            cached = (chosen, chosen); status = .ready(chosen)
            return chosen
        }
        // The best of ours for this Mac right now, then anything else that is able to do the job.
        let first = Self.machine.choose(from: installed, freeGB: Self.freeGB())?.id
        let ours = Set(LocalModel.all.map(\.id))
        // Never one of ours that this Mac can't run comfortably.
        for m in installed.filter({ !ours.contains($0) || $0 == first }).sorted(by: { a, b in a == first && b != first }) {
            let can = await abilities(m)
            if can.contains("tools"), can.contains("vision") { cached = (m, ""); status = .ready(m); return m }
        }
        status = .noModel
        throw RPCError(message: "Download the local AI in Settings → AI first")
    }

    func refresh() async {
        if case .downloading = status { return }
        cached = nil
        do { _ = try await model() } catch {
            if status != .notRunning, status != .noModel { status = .failed(error.localizedDescription) }
        }
    }

    /// Loads the model and lets it read the instructions, so the first request doesn't wait for either.
    func warmUp() async {
        guard let m = try? await model() else { return }
        let small = !Self.isStrong(m)
        let body: [String: Any] = ["model": m, "stream": false, "think": false, "keep_alive": "30m", "tools": APIBrain.tools(local: small),
                                   "messages": [["role": "system", "content": small ? AgentPrompt.local : AgentPrompt.base], ["role": "user", "content": "Hello"]],
                                   "options": ["num_ctx": Self.contextSize(m), "num_predict": 1]]
        busy += 1; defer { busy -= 1 }
        if (try? await Self.post("/api/chat", body, timeout: 300)) != nil { loaded = m }
    }

    nonisolated static func contextSize(_ model: String) -> Int { LocalModel.named(model)?.contextSize ?? 12288 }
    /// Good enough for everything the online AIs get.
    nonisolated static func isStrong(_ model: String) -> Bool { LocalModel.named(model)?.strong ?? false }

    /// Asks the model, and keeps it in memory while it's working.
    func ask(_ messages: [[String: Any]], _ tools: [[String: Any]]) async throws -> [String: Any] {
        busy += 1; defer { busy -= 1 }
        let ps = try? await Self.get("/api/ps")
        let running = (ps?["models"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        // Ollama let go of it after a quiet half hour: choose again for the memory that's free now.
        if let l = loaded, !running.contains(l) { loaded = nil }
        let m = try await model()
        if !running.contains(m) { onWaking?() }
        let r = try await Self.chat(model: m, messages: messages, tools: tools)
        loaded = m
        return r
    }

    /// Use this one from now on. Empty means Cloudy decides.
    func use(_ id: String) async {
        if let old = loaded, old != id { loaded = nil; _ = try? await Self.post("/api/generate", ["model": old, "keep_alive": 0], timeout: 10) }
        UserDefaults.standard.set(id, forKey: "model.ollama")
        await refresh()
        await warmUp()
    }

    func remove(_ id: String) async {
        var req = URLRequest(url: URL(string: Self.server + "/api/delete")!)
        req.httpMethod = "DELETE"
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["model": id])
        _ = try? await URLSession.shared.data(for: req)
        if chosen == id { UserDefaults.standard.removeObject(forKey: "model.ollama") }
        if loaded == id { loaded = nil }
        await refresh()
    }

    func download(_ m: LocalModel) {
        guard pulling == nil else { return }
        let disk = (try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? .max
        guard Double(disk) / 1e9 > m.gb + 10 else { status = .failed("\(m.name) needs \(Int(m.gb.rounded(.up))) GB, and your disk needs some space left too"); return }
        status = .downloading(0); pullingID = m.id
        pulling = Task {
            defer { pulling = nil; pullingID = nil }
            do {
                var req = URLRequest(url: URL(string: Self.server + "/api/pull")!)
                req.httpMethod = "POST"
                req.timeoutInterval = 600
                req.httpBody = try JSONSerialization.data(withJSONObject: ["model": m.id])
                let (bytes, _) = try await URLSession.shared.bytes(for: req)
                var parts: [String: (done: Double, total: Double)] = [:]
                for try await line in bytes.lines {
                    guard let j = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else { continue }
                    if let e = j["error"] as? String { throw RPCError(message: e) }
                    if let d = j["digest"] as? String, let total = (j["total"] as? NSNumber)?.doubleValue {
                        parts[d] = ((j["completed"] as? NSNumber)?.doubleValue ?? 0, total)
                        let all = parts.values.reduce(0) { $0 + $1.total }
                        if all > 0 { status = .downloading(parts.values.reduce(0) { $0 + $1.done } / all) }
                    }
                }
                status = .checking
                // Its own pick stays automatic. Anything else you downloaded because you want that one.
                await use(m.id == Self.machine.best?.id ? "" : m.id)
            } catch is CancellationError {
                status = .noModel
            } catch { status = .failed(error.localizedDescription) }
        }
    }

    func cancelDownload() { pulling?.cancel() }

    private func installed() async -> [String]? {
        guard let j = try? await Self.get("/api/tags") else { return nil }
        let names = (j["models"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        onThisMac = names
        return names
    }

    private func abilities(_ model: String) async -> Set<String> {
        let j = try? await Self.post("/api/show", ["model": model], timeout: 10)
        return Set(j?["capabilities"] as? [String] ?? [])
    }

    // MARK: Chat

    /// Ollama's own chat address: unlike the OpenAI-style one, it lets us ask for enough room for a whole screen.
    nonisolated static func chat(model: String, messages: [[String: Any]], tools: [[String: Any]]) async throws -> [String: Any] {
        let native: [[String: Any]] = messages.map { m in
            var out: [String: Any] = ["role": m["role"] ?? "user"]
            if let parts = m["content"] as? [[String: Any]] {
                out["content"] = parts.compactMap { $0["text"] as? String }.joined(separator: "\n")
                let images = parts.compactMap { ($0["image_url"] as? [String: Any])?["url"] as? String }.compactMap { $0.split(separator: ",").last.map(String.init) }
                if !images.isEmpty { out["images"] = images }
            } else { out["content"] = m["content"] ?? "" }
            if let calls = m["tool_calls"] as? [[String: Any]] {
                out["tool_calls"] = calls.compactMap { c -> [String: Any]? in
                    guard let f = c["function"] as? [String: Any], let name = f["name"] else { return nil }
                    let args = (f["arguments"] as? String).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) } ?? [String: Any]()
                    return ["function": ["name": name, "arguments": args]]
                }
            }
            return out
        }
        var body: [String: Any] = ["model": model, "messages": native, "tools": tools, "stream": false, "think": false, "keep_alive": "30m",
                                   "options": ["num_ctx": contextSize(model), "temperature": 0.1, "num_predict": 1500]]
        let j: [String: Any]
        do { j = try await post("/api/chat", body, timeout: 300) } catch let e as RPCError {
            // Small models sometimes write a broken function call. A second try is usually fine.
            Log.write("local: \(e.message), trying again")
            body["options"] = ["num_ctx": contextSize(model), "temperature": 0.5, "num_predict": 1500]
            j = try await post("/api/chat", body, timeout: 300)
        }
        let msg = j["message"] as? [String: Any] ?? [:]
        let secs = { (k: String) in ((j[k] as? NSNumber)?.doubleValue ?? 0) / 1e9 }
        Log.write(String(format: "local: load %.1fs, read %@ tokens %.1fs, wrote %@ tokens %.1fs", secs("load_duration"), "\(j["prompt_eval_count"] ?? 0)",
                         secs("prompt_eval_duration"), "\(j["eval_count"] ?? 0)", secs("eval_duration")))
        var reply: [String: Any] = ["role": "assistant", "content": msg["content"] as? String ?? ""]
        let calls = (msg["tool_calls"] as? [[String: Any]] ?? []).enumerated().compactMap { i, c -> [String: Any]? in
            guard let f = c["function"] as? [String: Any], let name = f["name"] as? String,
                  let args = try? JSONSerialization.data(withJSONObject: f["arguments"] as? [String: Any] ?? [:]) else { return nil }
            return ["id": "call_\(i)", "type": "function", "function": ["name": name, "arguments": String(decoding: args, as: UTF8.self)]]
        }
        if !calls.isEmpty { reply["tool_calls"] = calls }
        return ["choices": [["message": reply]]]
    }

    nonisolated static func get(_ path: String) async throws -> [String: Any] {
        var req = URLRequest(url: URL(string: server + path)!)
        req.timeoutInterval = 4
        return (try JSONSerialization.jsonObject(with: try await URLSession.shared.data(for: req).0)) as? [String: Any] ?? [:]
    }

    nonisolated static func post(_ path: String, _ body: [String: Any], timeout: TimeInterval) async throws -> [String: Any] {
        var req = URLRequest(url: URL(string: server + path)!)
        req.httpMethod = "POST"
        req.timeoutInterval = timeout
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        if let http = resp as? HTTPURLResponse, http.statusCode >= 300 { throw RPCError(message: "Ollama: " + (j["error"] as? String ?? "HTTP \(http.statusCode)")) }
        return j
    }
}
