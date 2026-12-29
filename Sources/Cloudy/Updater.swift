import AppKit
import CloudyCore

/// Keeps Cloudy up to date by itself: checks quietly, downloads in the background, restarts when you're not using it,
/// and then says what's new. Checking sends nothing about you; it only reads one small file from the website.
@MainActor @Observable
final class Updater {
    static let shared = Updater()
    static let publicKey = "bw7KK6wHBYAGmlw+amKG5zIzlj21R+uTd3xtiUcZlik="
    static let feed = URL(string: "https://cloudy.essam.biz/update.json")!

    enum Status: Equatable { case idle, checking, upToDate, downloading(String, Double), ready(String), installing, failed(String) }
    private(set) var status = Status.idle
    /// What changed, when this version has just replaced an older one.
    private(set) var whatsNew: [String] = []
    private(set) var checkedAt: Date?

    static var automatic: Bool {
        get { UserDefaults.standard.object(forKey: "autoUpdate") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "autoUpdate") }
    }

    private weak var state: AppState?
    /// True while Cloudy is doing something for you, or one of its windows is open.
    private var isBusy: () -> Bool = { true }
    private var prepared: (app: URL, info: UpdateInfo)?
    private var working = false
    private let installer = UpdateInstaller(app: Bundle.main.bundleURL, bundleID: Bundle.main.bundleIdentifier ?? "", support: CodexInstaller.supportDir)

    func start(state: AppState, isBusy: @escaping () -> Bool) {
        self.state = state; self.isBusy = isBusy
        let d = UserDefaults.standard, now = AppInfo.version
        if let last = d.string(forKey: "lastVersion"), UpdateFeed.isNewer(now, than: last) {
            whatsNew = d.string(forKey: "notesFor") == now ? d.stringArray(forKey: "updateNotes") ?? [] : []
            Log.write("updated: \(last) → \(now)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { state.flashDone("Updated to Cloudy \(now)" + (self.whatsNew.first.map { ". \($0)" } ?? ""), for: 7) }
        }
        d.set(now, forKey: "lastVersion")
        // Only once it's clearly up and running does the old version go.
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [installer] in installer.confirmStarted(now) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in Task { await self?.check() } }
        Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in Task { @MainActor in await self?.check() } }
        Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in Task { @MainActor in self?.installWhenQuiet() } }
    }

    /// Looks for a newer version and gets it ready. `asked`: you pressed the button, so problems are shown.
    func check(asked: Bool = false) async {
        guard !working, prepared == nil else { return }
        working = true; defer { working = false }
        status = .checking
        do {
            var req = URLRequest(url: Self.feed, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            req.setValue("Cloudy", forHTTPHeaderField: "User-Agent")
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError("Couldn't reach the website. Try again later") }
            let info = try UpdateFeed.read(data, publicKey: Self.publicKey)
            checkedAt = Date()
            let os = ProcessInfo.processInfo.operatingSystemVersion
            guard UpdateFeed.isNewer(info.version, than: AppInfo.version), asked || installer.failedVersion != info.version,
                  !UpdateFeed.isNewer(info.minOS, than: "\(os.majorVersion).\(os.minorVersion)") else { status = .upToDate; return }
            if let why = installer.obstacle { throw UpdateError("Cloudy \(info.version) is out. \(why)") }
            guard asked || Self.automatic else {
                status = .idle
                if UserDefaults.standard.string(forKey: "toldAbout") != info.version {
                    UserDefaults.standard.set(info.version, forKey: "toldAbout")
                    state?.flashDone("Cloudy \(info.version) is out. Get it in Settings", for: 7)
                }
                return
            }
            status = .downloading(info.version, 0)
            let zip = try await Download.file(info.url) { p in Task { @MainActor in if case .downloading = self.status { self.status = .downloading(info.version, p) } } }
            defer { try? FileManager.default.removeItem(at: zip) }
            let installer = installer
            prepared = (try await Task.detached { try installer.prepare(zip: zip, info: info) }.value, info)
            status = .ready(info.version)
            Log.write("update: \(info.version) is ready")
        } catch {
            Log.write("update: \(error.localizedDescription)")
            status = asked || (error as? UpdateError)?.message.contains("is out") == true ? .failed(error.localizedDescription) : .idle
        }
    }

    /// You're not talking to it, it isn't working, and nobody has touched the Mac for a minute.
    private func installWhenQuiet() {
        guard prepared != nil, Self.automatic, let state, [.idle, .muted].contains(state.phase), !isBusy(),
              CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!) > 60 else { return }
        install()
    }

    /// You're closing Cloudy anyway: put the new version in place now, so it's there the next time you open it.
    func installOnQuit() {
        guard let p = prepared, Self.automatic, let old = try? installer.swapIn(p.app) else { return }
        prepared = nil
        UserDefaults.standard.set(p.info.notes, forKey: "updateNotes")
        UserDefaults.standard.set(p.info.version, forKey: "notesFor")
        try? FileManager.default.removeItem(at: old.deletingLastPathComponent())
        Log.write("update: \(p.info.version) put in place while closing")
    }

    func install() {
        guard let p = prepared else { return }
        status = .installing
        do {
            let old = try installer.swapIn(p.app)
            UserDefaults.standard.set(p.info.notes, forKey: "updateNotes")
            UserDefaults.standard.set(p.info.version, forKey: "notesFor")
            do { try installer.relaunch(old: old, version: p.info.version) } catch { _ = try? installer.swapIn(old); throw error }
            prepared = nil
            Log.write("update: restarting as \(p.info.version)")
            NSApp.terminate(nil)
        } catch {
            prepared = nil
            Log.write("update: \(error.localizedDescription)")
            status = .failed(error.localizedDescription)
        }
    }
}

/// A download that says how far along it is.
private final class Download: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let progress: @Sendable (Double) -> Void
    private init(_ p: @escaping @Sendable (Double) -> Void) { progress = p }
    static func file(_ url: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let (tmp, resp) = try await URLSession.shared.download(from: url, delegate: Download(progress))
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError("The update couldn't be downloaded. Cloudy will try again later") }
        let keep = FileManager.default.temporaryDirectory.appendingPathComponent("cloudy-\(UUID().uuidString).zip")
        try FileManager.default.moveItem(at: tmp, to: keep)
        return keep
    }
    func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
    func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64, totalBytesWritten w: Int64, totalBytesExpectedToWrite t: Int64) { if t > 0 { progress(Double(w) / Double(t)) } }
}
