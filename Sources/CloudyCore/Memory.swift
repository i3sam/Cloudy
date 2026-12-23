import Foundation

/// Small, local, human-readable memory: facts and preferences, plus recent tasks.
/// Stored as JSON in ~/Library/Application Support/Cloudy/memory.json.
public final class MemoryStore: @unchecked Sendable {
    public struct Fact: Codable, Equatable, Identifiable, Sendable {
        public var id: UUID
        public var text: String
        public var createdAt: Date
        public var lastUsedAt: Date
        public init(text: String) {
            self.id = UUID(); self.text = text; self.createdAt = Date(); self.lastUsedAt = Date()
        }
    }

    public struct Task: Codable, Equatable, Identifiable, Sendable {
        public var id: UUID
        public var request: String
        public var outcome: String
        public var seconds: Double
        public var at: Date
        /// Where you were when you asked (app — window — web address).
        public var place: String?
        public init(request: String, outcome: String, seconds: Double, place: String? = nil) {
            self.id = UUID(); self.request = request; self.outcome = outcome; self.seconds = seconds; self.at = Date(); self.place = place
        }
    }

    struct Data: Codable { var facts: [Fact] = []; var history: [Task] = [] }

    private let url: URL
    private let lock = NSLock()
    private var data = Data()

    public init(directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        url = directory.appendingPathComponent("memory.json")
        if let d = try? Foundation.Data(contentsOf: url), let decoded = try? JSONDecoder.iso.decode(Data.self, from: d) {
            data = decoded
        }
    }

    public var facts: [Fact] { lock.withLock { data.facts } }
    public var history: [Task] { lock.withLock { data.history } }

    public func remember(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        lock.withLock {
            if let i = data.facts.firstIndex(where: { $0.text.caseInsensitiveCompare(t) == .orderedSame }) {
                data.facts[i].lastUsedAt = Date()
            } else {
                data.facts.append(Fact(text: t))
            }
        }
        save()
    }

    public func forget(_ id: UUID) {
        lock.withLock { data.facts.removeAll { $0.id == id } }
        save()
    }

    public func forgetAll() {
        lock.withLock { data = Data() }
        save()
    }

    public func log(_ task: Task) {
        lock.withLock {
            data.history.insert(task, at: 0)
            if data.history.count > 200 { data.history.removeLast(data.history.count - 200) }
        }
        save()
    }

    /// The facts most likely to matter for this request: word overlap first, then recency.
    public func relevant(to request: String, limit: Int = 12) -> [Fact] {
        let words = Set(request.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count > 2 })
        return facts
            .map { f -> (Fact, Int) in
                let fw = Set(f.text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
                return (f, fw.intersection(words).count)
            }
            .sorted { a, b in a.1 != b.1 ? a.1 > b.1 : a.0.lastUsedAt > b.0.lastUsedAt }
            .prefix(limit)
            .map { $0.0 }
    }

    private func save() {
        let snapshot = lock.withLock { data }
        if let d = try? JSONEncoder.iso.encode(snapshot) { try? d.write(to: url, options: .atomic) }
    }
}

extension JSONEncoder {
    static var iso: JSONEncoder { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.prettyPrinted]; return e }
}
extension JSONDecoder {
    static var iso: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }
}
