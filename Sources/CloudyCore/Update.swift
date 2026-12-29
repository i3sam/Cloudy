import CryptoKit
import Foundation
import Security

/// One version of Cloudy that can be installed, as published on the website.
public struct UpdateInfo: Codable, Equatable, Sendable {
    public var version: String
    public var url: URL
    public var sha256: String
    public var size: Int
    public var notes: [String]
    public var minOS: String
    public init(version: String, url: URL, sha256: String, size: Int, notes: [String], minOS: String) {
        self.version = version; self.url = url; self.sha256 = sha256; self.size = size; self.notes = notes; self.minOS = minOS
    }
}

public struct UpdateError: Error, LocalizedError, Equatable {
    public let message: String
    public init(_ m: String) { message = m }
    public var errorDescription: String? { message }
}

/// Reads the update file. It counts only if it was signed with Cloudy's own private key,
/// so even someone who takes over the website can't push a fake version to anyone.
public enum UpdateFeed {
    struct Signed: Codable { var payload: Data; var signature: Data }

    public static func read(_ data: Data, publicKey: String) throws -> UpdateInfo {
        guard let s = try? JSONDecoder().decode(Signed.self, from: data) else { throw UpdateError("The update information couldn't be read") }
        guard let raw = Data(base64Encoded: publicKey), let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw),
              key.isValidSignature(s.signature, for: s.payload) else { throw UpdateError("The update isn't signed by Cloudy, so it was ignored") }
        guard let info = try? JSONDecoder().decode(UpdateInfo.self, from: s.payload), info.url.scheme == "https" || info.url.host == "127.0.0.1" else { throw UpdateError("The update information couldn't be read") }
        return info
    }

    public static func sign(_ info: UpdateInfo, privateKey: Curve25519.Signing.PrivateKey) throws -> Data {
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let payload = try e.encode(info)
        return try e.encode(Signed(payload: payload, signature: privateKey.signature(for: payload)))
    }

    /// 0.10 is newer than 0.9, and 0.2 is the same as 0.2.0.
    public static func isNewer(_ a: String, than b: String) -> Bool {
        func parts(_ s: String) -> [Int]? {
            let p = s.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
            return p.isEmpty || p.contains(nil) ? nil : p.compactMap { $0 }
        }
        guard let x = parts(a), let y = parts(b) else { return false }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }
}

/// Puts a downloaded version in place of the running one.
public struct UpdateInstaller: Sendable {
    public let app: URL
    public let bundleID: String
    /// Small notes between the old version, the new one and the helper that restarts Cloudy.
    public let support: URL
    public init(app: URL, bundleID: String, support: URL) { self.app = app; self.bundleID = bundleID; self.support = support }

    public var startedFile: URL { support.appendingPathComponent("update-started") }
    public var failedFile: URL { support.appendingPathComponent("update-failed") }

    /// Why this copy can't replace itself, or nil when it can.
    public var obstacle: String? {
        if app.pathExtension != "app" { return "This copy can't update itself" }
        if app.path.hasPrefix("/Volumes/") || app.path.contains("/AppTranslocation/") { return "Move Cloudy to your Applications folder first, then open it from there" }
        if !FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path) || !FileManager.default.isWritableFile(atPath: app.path) { return "This Mac account isn't allowed to change apps. Download the new version from the website" }
        return nil
    }

    /// Checks the download and unpacks it next to the app. Returns the new app, ready to swap in.
    public func prepare(zip: URL, info: UpdateInfo) throws -> URL {
        let data = try Data(contentsOf: zip, options: .mappedIfSafe)
        guard data.count == info.size, SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == info.sha256.lowercased() else { throw UpdateError("The download was damaged. Cloudy will try again later") }
        // On the same disk as the app, so the swap is instant.
        let dir = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        do {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            p.arguments = ["-x", "-k", zip.path, dir.path]
            try p.run(); p.waitUntilExit()
            guard p.terminationStatus == 0, let new = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).first(where: { $0.pathExtension == "app" }) else { throw UpdateError("The update couldn't be unpacked") }
            try check(new, info)
            return new
        } catch { try? FileManager.default.removeItem(at: dir); throw error }
    }

    private func check(_ new: URL, _ info: UpdateInfo) throws {
        let plist = NSDictionary(contentsOf: new.appendingPathComponent("Contents/Info.plist"))
        guard plist?["CFBundleIdentifier"] as? String == bundleID, plist?["CFBundleShortVersionString"] as? String == info.version else { throw UpdateError("The update isn't the version it says it is") }
        var code: SecStaticCode?, need: SecRequirement?
        guard SecStaticCodeCreateWithPath(new as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString("identifier \"\(bundleID)\"" as CFString, [], &need) == errSecSuccess,
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode), need) == errSecSuccess else { throw UpdateError("The update is damaged, so it wasn't installed") }
    }

    /// Swaps the two in one step: there is never a moment without a working app. Returns where the old one is now.
    public func swapIn(_ new: URL) throws -> URL {
        guard renamex_np(new.path, app.path, UInt32(RENAME_SWAP)) == 0 else { throw UpdateError("macOS didn't allow the update (\(String(cString: strerror(errno))))") }
        return new
    }

    /// Starts the new version once this one has quit. If it doesn't come up properly, the old one comes back.
    public func relaunch(old: URL, version: String) throws {
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: startedFile)
        let script = """
        while kill -0 "$1" 2>/dev/null; do sleep 0.2; done
        sleep 0.5
        i=0; tries=0
        while [ $i -lt 90 ]; do
          if [ "$(cat "$4" 2>/dev/null)" = "$6" ]; then rm -f "$4"; rm -rf "$3"; rmdir "$(dirname "$3")" 2>/dev/null; exit 0; fi
          # macOS can take a moment to notice the old one has quit, and ignores the first try.
          if [ $((i % 5)) -eq 0 ] && ! /usr/bin/pgrep -qf "^$2/Contents/MacOS/"; then
            [ $tries -ge 5 ] && break
            /usr/bin/open -g "$2"; tries=$((tries+1))
          fi
          sleep 0.5; i=$((i+1))
        done
        printf '%s' "$6" > "$5"
        /usr/bin/pkill -f "^$2/Contents/MacOS/"; sleep 1
        mv "$2" "$3.broken" && mv "$3" "$2" && /usr/bin/open -g "$2"
        rm -rf "$3.broken"
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", script, "cloudy-update", String(ProcessInfo.processInfo.processIdentifier), app.path, old.path, startedFile.path, failedFile.path, version]
        p.standardInput = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try p.run()
    }

    /// Called by a version that is up and running: the helper can tidy the old one away.
    public func confirmStarted(_ version: String) { try? Data(version.utf8).write(to: startedFile) }
    /// A version that didn't start here before. Not tried again.
    public var failedVersion: String? { try? String(contentsOf: failedFile, encoding: .utf8) }
}
