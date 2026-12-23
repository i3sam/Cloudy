import AppKit
import ScreenCaptureKit
import Vision
import CloudyCore

private final class Once<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock(); private var c: CheckedContinuation<T?, Never>?
    init(_ c: CheckedContinuation<T?, Never>) { self.c = c }
    func finish(_ v: T?) { let k = lock.withLock { defer { c = nil }; return c }; k?.resume(returning: v) }
}

/// The result, or nil if it takes longer than `seconds`. Doesn't wait for a slow one to finish.
func within<T: Sendable>(_ seconds: Double, _ work: @escaping @Sendable () async -> T) async -> T? {
    return await withCheckedContinuation { c in
        let once = Once(c)
        Task.detached { once.finish(await work()) }
        Task.detached { try? await Task.sleep(for: .seconds(seconds)); once.finish(nil) }
    }
}

/// Cloudy's eyes: pictures of the screen, the text in them, and whether anything is still moving.
enum Sight {
    static var allowed: Bool { CGPreflightScreenCaptureAccess() }

    nonisolated(unsafe) private static var cached: (SCShareableContent, Date)?
    static func forget() { cached = nil }

    /// A picture of the display (or of `region`, global points), without Cloudy's own windows.
    static func picture(display: CGDirectDisplayID, region: CGRect? = nil, scale: CGFloat) async throws -> CGImage? {
        guard allowed else { return nil }
        let content: SCShareableContent
        if let c = cached, Date().timeIntervalSince(c.1) < 10 { content = c.0 } else {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            cached = (content, Date())
        }
        guard let d = content.displays.first(where: { $0.displayID == display }) ?? content.displays.first else { return nil }
        let me = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let config = SCStreamConfiguration()
        var size = CGSize(width: d.width, height: d.height)
        if let region {
            let b = CGDisplayBounds(d.displayID)
            let r = region.offsetBy(dx: -b.minX, dy: -b.minY).intersection(CGRect(origin: .zero, size: b.size))
            guard r.width >= 4, r.height >= 4 else { return nil }
            config.sourceRect = r
            size = r.size
        }
        config.width = max(8, Int(size.width * scale))
        config.height = max(8, Int(size.height * scale))
        config.showsCursor = false
        config.captureResolution = scale > 1 ? .best : .nominal
        return try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(display: d, excludingApplications: me, exceptingWindows: []), configuration: config)
    }

    static func jpeg(_ image: CGImage, quality: Double = 0.66) -> String? {
        NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: quality])
            .map { "data:image/jpeg;base64," + $0.base64EncodedString() }
    }

    static func display(at p: CGPoint) -> CGDirectDisplayID {
        var id = CGMainDisplayID(), n: UInt32 = 0
        CGGetDisplaysWithPoint(p, 1, &id, &n)
        return n > 0 ? id : CGMainDisplayID()
    }

    // MARK: Reading

    /// The good reader needs up to 90 s of one-time setup by macOS. Until then the quick one is used.
    nonisolated(unsafe) private static var sharp = false
    static func warmUp() {
        guard !sharp else { return }
        Task.detached(priority: .utility) {
            let t = Date()
            guard let c = CGContext(data: nil, width: 900, height: 380, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            c.setFillColor(.white); c.fill(CGRect(x: 0, y: 0, width: 900, height: 380))
            c.textPosition = CGPoint(x: 30, y: 100)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "Create new file, Open, Layers", attributes: [.font: NSFont.systemFont(ofSize: 44)])), c)
            // Each script loads its own reader the first time (Arabic alone took 26 s): do that now, not mid-command.
            for (i, line) in ["إنشاء ملف جديد", "创建新文件 新しいファイル", "Создать новый файл"].enumerated() {
                c.textPosition = CGPoint(x: 30, y: 190 + CGFloat(i) * 60)
                CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: line, attributes: [.font: NSFont.systemFont(ofSize: 44)])), c)
            }
            guard let img = c.makeImage() else { return }
            let r = VNRecognizeTextRequest()
            r.recognitionLevel = .accurate; r.usesLanguageCorrection = false; r.automaticallyDetectsLanguage = true
            do { try VNImageRequestHandler(cgImage: img).perform([r]) } catch { Log.write("reader setup failed: \(error)"); return }
            sharp = r.results?.isEmpty == false
            Log.write(String(format: "reader ready in %.1f s: %@", Date().timeIntervalSince(t), r.results?.first?.topCandidates(1).first?.string ?? "nothing read"))
        }
    }

    /// Every piece of text in the picture and where it is (global points). On this Mac, no network.
    static func read(_ image: CGImage, covering area: CGRect) -> [SeenText] {
        let r = VNRecognizeTextRequest()
        r.recognitionLevel = sharp ? .accurate : .fast
        r.usesLanguageCorrection = false
        if sharp { r.automaticallyDetectsLanguage = true }
        r.minimumTextHeight = 0
        do { try VNImageRequestHandler(cgImage: image).perform([r]) } catch { Log.write("reading failed: \(error)"); return [] }
        return (r.results ?? []).compactMap { o in
            guard let t = o.topCandidates(1).first, t.confidence >= 0.3 else { return nil }
            let b = o.boundingBox
            return SeenText(t.string, CGRect(x: area.minX + b.minX * area.width, y: area.minY + (1 - b.maxY) * area.height,
                                             width: b.width * area.width, height: b.height * area.height))
        }
    }

    /// Text on the display right now, sharp enough for small panels.
    static func readScreen(_ display: CGDirectDisplayID, region: CGRect? = nil) async -> [SeenText] {
        guard let img = try? await picture(display: display, region: region, scale: 2) else { return [] }
        let area = region?.intersection(CGDisplayBounds(display)) ?? CGDisplayBounds(display)
        return await Task.detached(priority: .userInitiated) { read(img, covering: area) }.value
    }

    // MARK: Movement

    struct Grey: Sendable { let px: [UInt8], w: Int, h: Int, area: CGRect }

    static func grey(_ display: CGDirectDisplayID, region: CGRect? = nil, width: CGFloat = 220) async -> Grey? {
        let screen = CGDisplayBounds(display), area = region?.intersection(screen) ?? screen
        guard let img = try? await picture(display: display, region: region, scale: min(1, width / max(1, area.width))) else { return nil }
        var px = [UInt8](repeating: 0, count: img.width * img.height)
        guard let c = CGContext(data: &px, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: img.width,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        c.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        return Grey(px: px, w: img.width, h: img.height, area: area)
    }

    /// A tiny grey copy, cheap to compare.
    static func thumbnail(_ display: CGDirectDisplayID, region: CGRect? = nil) async -> [UInt8]? { await grey(display, region: region)?.px }

    /// Did a stroke leave anything behind? Ignores the spot where it was pressed: a click alone can leave a dot there.
    static func marked(_ a: Grey?, _ b: Grey?, pressed: CGPoint) -> Bool? {
        guard let a, let b, a.w == b.w, a.h == b.h, a.w > 0, a.area == b.area else { return nil }
        let k = CGFloat(a.w) / a.area.width, x = (pressed.x - a.area.minX) * k, y = (pressed.y - a.area.minY) * k, r = 14 * k
        var n = 0
        for i in a.px.indices where abs(Int(a.px[i]) - Int(b.px[i])) > 10 {
            if hypot(CGFloat(i % a.w) - x, CGFloat(i / a.w) - y) > r { n += 1 }
        }
        return n >= 6
    }

    /// How much of the picture changed, 0…1.
    static func change(_ a: [UInt8]?, _ b: [UInt8]?) -> Double? {
        guard let a, let b, a.count == b.count, !a.isEmpty else { return nil }
        var n = 0
        for i in a.indices where abs(Int(a[i]) - Int(b[i])) > 10 { n += 1 }
        return Double(n) / Double(a.count)
    }

    /// Waits until the screen has stopped changing: at least `least`, never more than `most` seconds.
    static func settle(least: Double, most: Double) async {
        let start = Date()
        try? await Task.sleep(for: .seconds(least))
        guard allowed, most > least else { return }
        let d = display(at: AX.focusedWindowFrame()?.center ?? .zero)
        var last = await thumbnail(d)
        while Date().timeIntervalSince(start) < most, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(60))
            let now = await thumbnail(d)
            guard let c = change(last, now) else { return }
            if c < 0.002 { return }
            last = now
        }
    }
}
