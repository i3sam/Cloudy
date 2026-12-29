import AppKit
import CloudyCore
import CryptoKit

// MARK: - Installer

/// Finds or downloads OpenAI's open-source Codex CLI (pinned + checksum-verified).
enum CodexInstaller {
    static let version = "0.178.0"
    static let tarballURL = URL(string: "https://registry.npmjs.org/@openai/codex/-/codex-\(version)-darwin-arm64.tgz")!
    static let sha512 = "q28a5045JXJ76XC+YkT/YdBg3Ua9VkycXxhK2YEO41FeTWoFA/Vypsd2xpfp6//+k8oQp9c+Enhkb0IesB0yQg=="
    static let x64URL = URL(string: "https://registry.npmjs.org/@openai/codex/-/codex-\(version)-darwin-x64.tgz")!
    static let x64sha512 = "mJ/DMpC5UqlqcO44b0x50dNb674Ml4UZA44b5CmqqCm+PFcHUdQLkwprXF/moj+6H0MFapPKN4DX6eF3kE65sA=="

    static var supportDir: URL {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Cloudy")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static var engineDir: URL { supportDir.appendingPathComponent("engine/\(version)") }
    static var binary: URL { engineDir.appendingPathComponent("codex") }

    static var isArm: Bool {
        var info = utsname(); uname(&info)
        return withUnsafePointer(to: &info.machine) { $0.withMemoryRebound(to: CChar.self, capacity: 256) { String(cString: $0) } }.hasPrefix("arm")
    }

    /// Returns a usable codex binary, downloading it if needed. `progress` gets 0…1.
    static func ensure(progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        if FileManager.default.isExecutableFile(atPath: binary.path) { return binary }
        let (url, sum) = isArm ? (tarballURL, sha512) : (x64URL, x64sha512)
        let (tmp, _) = try await URLSession.shared.download(from: url, delegate: ProgressDelegate(progress))
        let data = try Data(contentsOf: tmp, options: .mappedIfSafe)
        guard Data(SHA512.hash(data: data)).base64EncodedString() == sum else {
            throw NSError(domain: "Cloudy", code: 1, userInfo: [NSLocalizedDescriptionKey: "Download checksum mismatch"])
        }
        let work = supportDir.appendingPathComponent("engine/tmp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["-xzf", tmp.path, "-C", work.path]
        try tar.run(); tar.waitUntilExit()
        guard tar.terminationStatus == 0 else { throw NSError(domain: "Cloudy", code: 2, userInfo: [NSLocalizedDescriptionKey: "Couldn't unpack the engine"]) }
        let triple = isArm ? "aarch64-apple-darwin" : "x86_64-apple-darwin"
        let bin = work.appendingPathComponent("package/vendor/\(triple)/bin")
        try? FileManager.default.removeItem(at: engineDir)
        try FileManager.default.createDirectory(at: engineDir.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: bin, to: engineDir)
        return binary
    }

    private final class ProgressDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
        let cb: @Sendable (Double) -> Void
        init(_ cb: @escaping @Sendable (Double) -> Void) { self.cb = cb }
        func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
        func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64, totalBytesWritten w: Int64, totalBytesExpectedToWrite t: Int64) {
            if t > 0 { cb(Double(w) / Double(t)) }
        }
    }
}

// MARK: - JSON-RPC over stdio

struct RPCError: Error, LocalizedError {
    let message: String
    var errorDescription: String? { UsageLimit.plain(message) ?? message }
}

final class CodexClient: @unchecked Sendable {
    private var process: Process?
    private var input: FileHandle?
    private var buffer = Data()
    private var nextID = 1
    private var pending: [Int: CheckedContinuation<[String: Any], Error>] = [:]
    private let lock = NSLock()
    private let writeQueue = DispatchQueue(label: "cloudy.codex.write")

    /// Notifications (method, params). Called on a background queue.
    var onNotification: (@Sendable (String, [String: Any]) -> Void)?
    /// Server → client requests (id, method, params). Must be answered with `respond`.
    var onRequest: (@Sendable (Any, String, [String: Any]) -> Void)?
    var onExit: (@Sendable () -> Void)?

    var isRunning: Bool { lock.withLock { process?.isRunning ?? false } }

    func start(binary: URL) throws {
        let p = Process()
        p.executableURL = binary
        p.arguments = ["app-server", "--stdio",
                       "-c", "model_provider=\"openai\"",
                       "-c", "web_search=\"disabled\"",
                       "-c", "features.shell_tool=false",
                       "-c", "features.apps=false",
                       "-c", "features.computer_use=false",
                       "-c", "features.browser_use=false",
                       "-c", "features.plugins=false",
                       "-c", "features.js_repl=false",
                       "-c", "features.memories=false",
                       "-c", "notify=[]"]
        p.currentDirectoryURL = CodexInstaller.supportDir
        var env = ProcessInfo.processInfo.environment
        env["RUST_LOG"] = "error"
        p.environment = env
        let inPipe = Pipe(), outPipe = Pipe(), errPipe = Pipe()
        p.standardInput = inPipe
        p.standardOutput = outPipe
        p.standardError = errPipe
        outPipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            self?.consume(d)
        }
        errPipe.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            Log.write("codex: " + (String(data: d, encoding: .utf8) ?? ""))
        }
        p.terminationHandler = { [weak self] _ in
            guard let self else { return }
            let waiting = self.lock.withLock { () -> [CheckedContinuation<[String: Any], Error>] in
                let w = Array(self.pending.values); self.pending.removeAll(); return w
            }
            waiting.forEach { $0.resume(throwing: RPCError(message: "The AI engine stopped")) }
            self.onExit?()
        }
        try p.run()
        lock.withLock { process = p; input = inPipe.fileHandleForWriting; buffer = Data() }
    }

    func stop() {
        lock.withLock { process }?.terminate()
    }

    private func consume(_ d: Data) {
        var lines: [Data] = []
        lock.withLock {
            buffer.append(d)
            while let nl = buffer.firstIndex(of: 10) {
                lines.append(buffer.subdata(in: buffer.startIndex..<nl))
                buffer.removeSubrange(buffer.startIndex...nl)
            }
        }
        for line in lines where !line.isEmpty {
            guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
            handle(obj)
        }
    }

    private func handle(_ m: [String: Any]) {
        let method = m["method"] as? String
        if let method, let id = m["id"] {
            onRequest?(id, method, m["params"] as? [String: Any] ?? [:])
        } else if let method {
            onNotification?(method, m["params"] as? [String: Any] ?? [:])
        } else if let id = (m["id"] as? Int) ?? (m["id"] as? NSNumber)?.intValue {
            let cont = lock.withLock { pending.removeValue(forKey: id) }
            if let err = m["error"] as? [String: Any] {
                cont?.resume(throwing: RPCError(message: err["message"] as? String ?? "Engine error"))
            } else {
                cont?.resume(returning: m["result"] as? [String: Any] ?? [:])
            }
        }
    }

    private func send(_ obj: [String: Any]) {
        guard var data = try? JSONSerialization.data(withJSONObject: obj) else { return }
        data.append(10)
        let h = lock.withLock { input }
        writeQueue.async { try? h?.write(contentsOf: data) }
    }

    func request(_ method: String, _ params: [String: Any], timeout: TimeInterval = 30) async throws -> [String: Any] {
        let id = lock.withLock { () -> Int in nextID += 1; return nextID }
        return try await withCheckedThrowingContinuation { cont in
            lock.withLock { pending[id] = cont }
            send(["id": id, "method": method, "params": params])
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self] in
                guard let self, let c = self.lock.withLock({ self.pending.removeValue(forKey: id) }) else { return }
                c.resume(throwing: RPCError(message: "\(method) timed out"))
            }
        }
    }

    func notify(_ method: String, _ params: [String: Any] = [:]) {
        send(["method": method, "params": params])
    }

    func respond(_ id: Any, result: [String: Any]) {
        send(["id": id, "result": result])
    }

    func respondError(_ id: Any, code: Int = -32601, message: String) {
        send(["id": id, "error": ["code": code, "message": message]])
    }
}

// MARK: - Log

enum Log {
    static let url: URL = {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Cloudy")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("cloudy.log")
    }()
    private static let q = DispatchQueue(label: "cloudy.log")

    static func clear() { q.async { try? FileManager.default.removeItem(at: url) } }

    /// Keeps the newest part, so the log never grows without end.
    static func trim(to limit: Int = 1_000_000) {
        q.async {
            guard let d = try? Data(contentsOf: url), d.count > limit else { return }
            let tail = d.suffix(limit / 2)
            try? tail.suffix(from: tail.firstIndex(of: 10).map { tail.index(after: $0) } ?? tail.startIndex).write(to: url)
        }
    }

    static func write(_ s: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(s.trimmingCharacters(in: .whitespacesAndNewlines))\n"
        q.async {
            if let h = try? FileHandle(forWritingTo: url) {
                h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close()
            } else {
                try? line.data(using: .utf8)!.write(to: url)
            }
        }
    }
}
