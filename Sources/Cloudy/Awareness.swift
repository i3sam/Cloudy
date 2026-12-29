import AppKit
import ApplicationServices
import CoreAudio
import CloudyCore

/// Looks at what's open and what's making sound, without switching to anything.
enum Awareness {
    struct Found { var app: NSRunningApplication; var window: AXUIElement; var tab: AXFind.Tab; var info: OpenTab }

    static func apps() -> [String] {
        NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.processIdentifier != getpid() }.compactMap(\.localizedName)
    }

    /// Every tab in every browser window. Private windows are left out.
    static func tabs(budgetMs: Double = 250) -> [Found] {
        guard AX.trusted else { return [] }
        let end = Date().addingTimeInterval(budgetMs / 1000)
        var out: [Found] = []
        for app in NSWorkspace.shared.runningApplications where Browser.bundleIDs.contains(app.bundleIdentifier ?? "") {
            let name = app.localizedName ?? "Browser"
            let root = AX.app(app.realPID)
            var windows = (AX.attr(root, kAXWindowsAttribute) as [AXUIElement]?) ?? []
            // A window in full screen or on another desktop isn't in that list, but the app still names it as its main one.
            for w in [AX.element(root, kAXFocusedWindowAttribute), AX.element(root, kAXMainWindowAttribute)].compactMap({ $0 }) where !windows.contains(where: { CFEqual($0, w) }) { windows.append(w) }
            for w in windows.prefix(8) {
                let left = end.timeIntervalSinceNow * 1000
                guard left > 5 else { return out }
                let title: String = AX.attr(w, kAXTitleAttribute) ?? ""
                if title.range(of: #"\b(incognito|inprivate|private( browsing| window)?)\b"#, options: [.regularExpression, .caseInsensitive]) != nil { continue }
                out += AXFind.tabs(in: w, budgetMs: min(120, left)).map { Found(app: app, window: w, tab: $0, info: OpenTab(browser: name, title: $0.title, showing: $0.selected)) }
            }
        }
        return out
    }

    /// Apps sending sound to the speakers now. Reads macOS's own list; it hears nothing.
    static func playing() -> [String] {
        func ids(_ on: AudioObjectID, _ sel: AudioObjectPropertySelector) -> [AudioObjectID] {
            var a = AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var size: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(on, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
            var list = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
            guard AudioObjectGetPropertyData(on, &a, 0, nil, &size, &list) == noErr else { return [] }
            return list
        }
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.processIdentifier != getpid() }
        var names: [String] = []
        for p in ids(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList) {
            guard ids(p, kAudioProcessPropertyIsRunningOutput).first == 1 else { continue }
            var a = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyBundleID, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var size = UInt32(MemoryLayout<CFString?>.size), s: Unmanaged<CFString>?
            guard AudioObjectGetPropertyData(p, &a, 0, nil, &size, &s) == noErr, let id = s?.takeRetainedValue() as String?, !id.isEmpty else { continue }
            // A browser plays through a helper: “com.google.Chrome.helper” is Chrome.
            let app = running.filter { b in b.bundleIdentifier.map { id == $0 || id.hasPrefix($0 + ".") } ?? false }.max { ($0.bundleIdentifier ?? "").count < ($1.bundleIdentifier ?? "").count }
                ?? (id.hasPrefix("com.apple.WebKit") ? running.first { $0.bundleIdentifier == "com.apple.Safari" } : nil)
            if let n = app?.localizedName, !names.contains(n) { names.append(n) }
        }
        return names
    }
}
