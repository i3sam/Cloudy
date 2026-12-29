import Foundation

/// Something Cloudy can do instantly, on the Mac, without asking an AI.
public enum Intent: Equatable, Sendable {
    // Browser and tabs
    case newTab
    case closeTab
    case reopenTab
    case nextTab
    case previousTab
    /// ⌘1…⌘8; 0 means the last tab (⌘9).
    case goToTab(Int)
    case back
    case forward
    case reload
    case openURL(String)
    case search(String)
    /// Finds it on YouTube and plays the first result.
    case playVideo(String)
    case zoomIn
    case zoomOut
    case find(String?)

    // Apps and windows
    case openApp(String)
    case quitApp(String?)
    case switchTo(String)
    case newWindow
    case closeWindow
    case minimize
    case fullScreen
    case hideApp
    case missionControl

    // Scrolling
    case scroll(ScrollRequest)
    case stopScrolling

    // System
    case volumeUp
    case volumeDown
    case setVolume(Int)
    case changeVolume(Int)
    case info(Info)
    case brightness(LevelChange)
    case mute
    case unmute
    case darkMode(Bool)
    case playPause
    case nextTrack
    case previousTrack
    case screenshot
    case lockScreen

    // Editing
    case typeText(String)
    /// Click something on screen by its name, in whatever app is in front.
    case click(String)
    /// Type a reply into the open chat, then ask before sending.
    case reply(String)
    case pressKeys(String)
    case copy
    case paste
    case cut
    case undo
    case redo
    case selectAll
    case save

    // Control
    case stop

    /// Short, friendly label shown in the Island after it runs.
    public var doneLabel: String {
        switch self {
        case .newTab: return "New tab"
        case .closeTab: return "Closed tab"
        case .reopenTab: return "Reopened tab"
        case .nextTab: return "Next tab"
        case .previousTab: return "Previous tab"
        case .goToTab(let n): return n == 0 ? "Last tab" : "Tab \(n)"
        case .back: return "Back"
        case .forward: return "Forward"
        case .reload: return "Reloaded"
        case .openURL(let u): return "Opened \(u)"
        case .search(let q): return "Searched “\(q)”"
        case .playVideo(let q): return "Playing \(q)"
        case .zoomIn: return "Zoomed in"
        case .zoomOut: return "Zoomed out"
        case .find: return "Find"
        case .openApp(let a): return "Opened \(a.capitalized)"
        case .quitApp(let a): return a.map { "Quit \($0.capitalized)" } ?? "Quit app"
        case .switchTo(let a): return "Switched to \(a.capitalized)"
        case .newWindow: return "New window"
        case .closeWindow: return "Closed window"
        case .minimize: return "Minimized"
        case .fullScreen: return "Full screen"
        case .hideApp: return "Hidden"
        case .missionControl: return "Mission Control"
        case .scroll(let r): return r.label
        case .stopScrolling: return "Stopped"
        case .volumeUp: return "Volume up"
        case .volumeDown: return "Volume down"
        case .setVolume(let v): return "Volume \(v)%"
        case .changeVolume(let v): return v > 0 ? "Volume up" : "Volume down"
        case .info: return "Here you go"
        case .brightness: return "Brightness"
        case .mute: return "Muted"
        case .unmute: return "Unmuted"
        case .darkMode(let on): return on ? "Dark mode on" : "Dark mode off"
        case .playPause: return "Play / pause"
        case .nextTrack: return "Next track"
        case .previousTrack: return "Previous track"
        case .screenshot: return "Screenshot saved"
        case .lockScreen: return "Locked"
        case .typeText: return "Typed"
        case .click(let n): return "Clicked \(n)"
        case .reply: return "Reply ready"
        case .pressKeys(let k): return IntentParser.plain(k)
        case .copy: return "Copied"
        case .paste: return "Pasted"
        case .cut: return "Cut"
        case .undo: return "Undone"
        case .redo: return "Redone"
        case .selectAll: return "Selected all"
        case .save: return "Saved"
        case .stop: return "Stopped"
        }
    }
}

public enum ScrollDirection: String, Equatable, Sendable { case up, down }

public enum ScrollAmount: String, Equatable, Sendable {
    /// ~0.35 viewport, gentle.
    case little
    /// Default: ~0.8 viewport, slow and natural.
    case page
    /// Only when asked: ~2.5 viewports, quick.
    case fast
    /// Jump to the very top / bottom.
    case edge
    /// Keep scrolling slowly until told to stop.
    case continuous
}

public struct ScrollRequest: Equatable, Sendable {
    public var direction: ScrollDirection
    public var amount: ScrollAmount
    public var times: Int

    public init(direction: ScrollDirection, amount: ScrollAmount = .page, times: Int = 1) {
        self.direction = direction
        self.amount = amount
        self.times = max(1, min(times, 10))
    }

    public var label: String {
        switch amount {
        case .edge: return direction == .down ? "Bottom of page" : "Top of page"
        case .continuous: return "Scrolling \(direction.rawValue)…"
        case .fast: return "Scrolled \(direction.rawValue) fast"
        case .little: return "Scrolled \(direction.rawValue) a bit"
        case .page: return times > 1 ? "Scrolled \(direction.rawValue) ×\(times)" : "Scrolled \(direction.rawValue)"
        }
    }
}
