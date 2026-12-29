import Foundation

/// A model that runs on your own computer, through Ollama. All of these can see the screen and use tools.
public struct LocalModel: Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let maker: String
    public let gb: Double
    /// Higher is better at Cloudy's job. Only used to choose between models that are quick enough.
    let rank: Int
    /// Reads and writes with all of its size at once, so it needs a faster chip than its size suggests.
    let dense: Bool
    /// Good enough for the full instructions, every tool and a picture of the screen at each step.
    public let strong: Bool
    /// Offered, but never chosen by itself: it answers slower and takes most of the memory.
    public let heavy: Bool
    public let note: String

    /// What it takes while running: the model, plus room for what it's reading.
    public var memoryGB: Double { gb * 1.05 + (strong ? 4 : 1.5) }
    public var contextSize: Int { strong ? 32768 : 12288 }

    public static let all: [LocalModel] = [
        .init(id: "ministral-3:3b", name: "Ministral 3", maker: "Mistral", gb: 3.0, rank: 1, dense: true, strong: false, heavy: false, note: "Small and light. Simple requests."),
        .init(id: "ministral-3:8b", name: "Ministral 3 8B", maker: "Mistral", gb: 6.0, rank: 2, dense: true, strong: false, heavy: false, note: "A step up, still light."),
        .init(id: "gemma4:12b-it-qat", name: "Gemma 4 12B", maker: "Google", gb: 7.2, rank: 3, dense: true, strong: false, heavy: false, note: "Better at understanding the screen."),
        .init(id: "gemma4:26b-a4b-it-qat", name: "Gemma 4 26B", maker: "Google", gb: 15.6, rank: 4, dense: false, strong: true, heavy: false, note: "Strong and quick for its size."),
        .init(id: "qwen3.6:35b-a3b", name: "Qwen 3.6 35B", maker: "Alibaba", gb: 22.6, rank: 5, dense: false, strong: true, heavy: false, note: "Strong at tasks with several steps."),
        .init(id: "qwen4:35b-a3b", name: "Qwen 4 35B", maker: "Alibaba", gb: 37.0, rank: 6, dense: false, strong: true, heavy: false, note: "The newest. Long tasks, and still quick."),
        .init(id: "qwen3.5:122b", name: "Qwen 3.5 122B", maker: "Alibaba", gb: 81.4, rank: 7, dense: false, strong: true, heavy: true, note: "The biggest. Knows more, answers slower."),
    ]
    public static func named(_ id: String) -> LocalModel? { all.first { $0.id == id || $0.id + ":latest" == id } }
}

/// What this computer can run while you keep working on it.
public struct Machine: Equatable, Sendable {
    public var chip: String
    public var memoryGB: Double
    /// The most the graphics chip may use at once.
    public var gpuGB: Double
    public init(chip: String, memoryGB: Double, gpuGB: Double) { self.chip = chip; self.memoryGB = memoryGB; self.gpuGB = gpuGB }

    /// Always left alone for you and your apps: 30% of the memory, and never less than 10 GB.
    public var keptFreeGB: Double { max(10, memoryGB * 0.3) }
    var fast: Bool { ["Pro", "Max", "Ultra"].contains { chip.contains($0) } }

    public func fits(_ m: LocalModel) -> Bool { m.memoryGB <= min(memoryGB - keptFreeGB, gpuGB) }

    /// The best model that leaves your computer free to work and answers quickly. Nil when there isn't one.
    public var best: LocalModel? {
        LocalModel.all.filter { fits($0) && !$0.heavy && (fast || !$0.dense || $0.gb <= 6) }.max { $0.rank < $1.rank }
    }

    /// The only ones worth showing on this computer: the best one, a stronger one if there's room to spare,
    /// and a lighter one if that is still good. Never more than three, and never one that would disappoint.
    public var suggestions: [LocalModel] {
        guard let best else { return [] }
        let stronger = LocalModel.all.last { $0.heavy && fits($0) }
        let lighter = LocalModel.all.last { $0.strong && !$0.heavy && $0.rank < best.rank }
        return [best] + [stronger, lighter].compactMap { $0 }
    }
    /// This computer can run a good AI by itself. Otherwise an online one is the better choice.
    public var isGoodForLocalAI: Bool { best?.strong ?? false }

    /// Which of the models already here to use now. `freeGB` is the memory that's free at this moment:
    /// when a big app needs it, a smaller model steps in rather than slowing everything down.
    public func choose(from installed: [String], freeGB: Double) -> LocalModel? {
        let ours = LocalModel.all.filter { m in installed.contains { $0 == m.id || $0 == m.id + ":latest" } && fits(m) && !m.heavy }
        return ours.filter { $0.memoryGB + 2 <= freeGB }.max { $0.rank < $1.rank } ?? ours.min { $0.gb < $1.gb }
    }
}
