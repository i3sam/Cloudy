import AppKit
import CloudyCore
import ScreenCaptureKit

/// One thing on screen the agent can act on.
struct ScreenElement {
    let id: Int
    let role: String
    let label: String
    let frame: CGRect      // global points, top-left origin
    /// Nil when it was read off the picture rather than described by the app.
    var element: AXUIElement?
}

/// What the agent sees: a picture plus a numbered list of controls.
/// Where you are right now: app, window title and (in a browser) the web address.
enum Place {
    static func current() -> String {
        guard let app = NSWorkspace.shared.frontmostApplication else { return "" }
        // One name in every language, so the safety rules always recognise it.
        var parts = [app.bundleIdentifier == Phone.id ? Safety.phone : app.localizedName ?? ""]
        if AX.trusted, let win = AX.element(AX.app(app.realPID), kAXFocusedWindowAttribute) {
            if let t: String = AX.attr(win, kAXTitleAttribute), !t.isEmpty { parts.append("“\(t)”") }
            if Browser.bundleIDs.contains(app.bundleIdentifier ?? ""), let u = webURL(in: win) { parts.append(u) }
        }
        return parts.joined(separator: " — ")
    }

    /// The address of the page in this browser window (its web area's AXURL), time-boxed.
    nonisolated static func webURL(in win: AXUIElement, budgetMs: Double = 60) -> String? {
        let deadline = Date().addingTimeInterval(budgetMs / 1000)
        var queue: [AXUIElement] = [win]
        var seen = 0
        while !queue.isEmpty, Date() < deadline, seen < 400 {
            let el = queue.removeFirst(); seen += 1
            let role: String = AX.attr(el, kAXRoleAttribute) ?? ""
            if role == "AXWebArea" {
                if let u: URL = AX.attr(el, "AXURL") { return u.absoluteString }
                if let u: String = AX.attr(el, "AXURL") { return u }
                continue
            }
            queue.append(contentsOf: AX.children(el))
        }
        return nil
    }
}

struct Snapshot {
    var appName = ""
    var pid: pid_t = 0
    var windowTitle = ""
    var task = ""
    var place = ""
    var elements: [ScreenElement] = []
    var imageDataURL: String?
    var menus: [String] = []
    /// Other windows you can see, front to back.
    var others: [(app: String, title: String, frame: CGRect)] = []
    /// What else is open: apps, tabs, and what's playing.
    var openApps: [String] = []
    var openTabs: [OpenTab] = []
    var playing: [String] = []
    /// The app describes little of itself (canvas apps, games): rely on the picture.
    var pictureOnly = false
    /// The picture is only the iPhone's screen, not the whole display.
    var phone = false
    var url: String? { place.components(separatedBy: " — ").last.flatMap { $0.hasPrefix("http") ? $0 : nil } }
    var displayFrame: CGRect = .zero   // global points of the captured display
    var pixelsPerPoint: CGFloat = 1     // image pixels per point

    func toImage(_ p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x - displayFrame.minX) * pixelsPerPoint, y: (p.y - displayFrame.minY) * pixelsPerPoint)
    }
    func toScreen(x: Double, y: Double) -> CGPoint {
        CGPoint(x: displayFrame.minX + x / pixelsPerPoint, y: displayFrame.minY + y / pixelsPerPoint)
    }
    func element(_ id: Int) -> ScreenElement? { elements.first { $0.id == id } }

    /// For small models on this Mac. Positions cost more to read than everything else together, and an id is enough to click.
    private var shortText: String {
        var lines = ["Front app: \(appName)" + (windowTitle.isEmpty ? "" : " — window “\(windowTitle.prefix(70))”")]
        if let url { lines.append("Page address: \(url.prefix(120))") }
        let around = Situation.text(front: appName, apps: openApps, tabs: openTabs, playing: playing, short: true)
        if !around.isEmpty { lines.append(around) }
        if imageDataURL != nil { lines.append("Screenshot: \(Int(displayFrame.width * pixelsPerPoint))×\(Int(displayFrame.height * pixelsPerPoint)) px.") }
        if !menus.isEmpty { lines.append("Its menus: " + menus.joined(separator: ", ")) }
        lines.append(elements.isEmpty ? "No controls listed. Call look." : "Controls ([id] role “label”):")
        for e in ShortList.pick(elements.map { ($0.role, $0.label) }, task: task, limit: 45).map({ elements[$0] }) { lines.append("[\(e.id)] \(e.role) “\(e.label.prefix(48))”") }
        return lines.joined(separator: "\n")
    }

    var text: String {
        if Provider.current == .ollama { return shortText }
        var lines = ["Front app: \(appName)" + (windowTitle.isEmpty ? "" : " — window “\(windowTitle)”")]
        if let url { lines.append("Page address: \(url)") }
        if imageDataURL != nil {
            lines.append("Screenshot: \(Int(displayFrame.width * pixelsPerPoint))×\(Int(displayFrame.height * pixelsPerPoint)) px.")
        }
        if !menus.isEmpty { lines.append("Its menus (use the menu action): " + menus.joined(separator: ", ")) }
        if !others.isEmpty {
            lines.append("Also visible: " + others.map { o in
                let a = toImage(o.frame.origin), b = toImage(CGPoint(x: o.frame.maxX, y: o.frame.maxY))
                return "\(o.app)" + (o.title.isEmpty ? "" : " “\(o.title.prefix(50))”") + " @\(Int(a.x)),\(Int(a.y))–\(Int(b.x)),\(Int(b.y))"
            }.joined(separator: "; "))
        }
        let around = Situation.text(front: appName, apps: openApps, tabs: openTabs, playing: playing)
        if !around.isEmpty { lines.append(around) }
        if phone { lines.append("That picture is the user's iPhone screen, nothing else. Everything you click, type or scroll now happens on the iPhone.") }
        if pictureOnly { lines.append("This app describes little of itself. Trust the screenshot: icons and canvas have no id, so aim with x,y (use zoom for small icons).") }
        if elements.isEmpty {
            lines.append("No controls listed; use x,y from the screenshot.")
        } else {
            lines.append("Controls (id, role, label, centre x,y in screenshot px):")
            for e in elements {
                let c = toImage(e.frame.center)
                lines.append("[\(e.id)] \(e.role) “\(e.label)” @\(Int(c.x)),\(Int(c.y))")
            }
        }
        return lines.joined(separator: "\n")
    }
}

enum Perception {
    /// Local models read a smaller picture much faster.
    static var maxImageWidth: CGFloat { Provider.current == .ollama ? 1024 : 1600 }

    static func snapshot(withImage: Bool = true) async -> Snapshot {
        var snap = Snapshot()
        let front = NSWorkspace.shared.frontmostApplication
        snap.appName = front?.localizedName ?? "Unknown"
        snap.pid = front?.realPID ?? 0
        if front?.bundleIdentifier == Phone.id, let f = Phone.frame() { return await phone(snap, f) }
        let windowFrame = AX.focusedWindowFrame()
        let display = displayFor(windowFrame)
        snap.displayFrame = CGDisplayBounds(display)
        snap.pixelsPerPoint = min(1, maxImageWidth / max(1, snap.displayFrame.width))

        async let elementsTask: (String, [ScreenElement]) = Task.detached(priority: .userInitiated) {
            collectElements(pid: front?.realPID)
        }.value
        async let menusTask = Task.detached { Menus.titles() }.value
        async let aroundTask = Task.detached(priority: .userInitiated) { withImage ? (Awareness.apps(), Awareness.tabs().map(\.info), Awareness.playing()) : ([], [], []) }.value
        if withImage { snap.imageDataURL = await capture(display: display, pixelsPerPoint: snap.pixelsPerPoint) }
        var (title, elements) = await elementsTask
        snap.menus = await menusTask
        (snap.openApps, snap.openTabs, snap.playing) = await aroundTask
        snap.place = await Task.detached { Place.current() }.value
        snap.windowTitle = title
        snap.others = otherWindows(besides: front?.realPID, on: snap.displayFrame)
        // Few named controls? Read the text off the picture, so “click Create new” still has a target.
        if elements.filter({ !$0.label.isEmpty }).count < 30 {
            snap.pictureOnly = !Browser.bundleIDs.contains(front?.bundleIdentifier ?? "")
            let extra = ScreenMatch.extra(await within(2, { await Sight.readScreen(display) }) ?? [], besides: elements.map { ($0.label, $0.frame) })
                .filter { $0.frame.minY > snap.displayFrame.minY + 30 }
            for t in extra.prefix(140) {
                elements.append(ScreenElement(id: elements.count + 1, role: "seen text", label: String(t.text.prefix(70)), frame: t.frame, element: nil))
            }
        }
        snap.elements = elements
        return snap
    }

    /// Just the iPhone, close up: sharper to read and nothing else on your Mac goes along.
    private static func phone(_ base: Snapshot, _ f: CGRect) async -> Snapshot {
        var snap = base
        snap.appName = Safety.phone; snap.windowTitle = ""; snap.place = Safety.phone
        snap.phone = true; snap.pictureOnly = true
        snap.displayFrame = f
        snap.pixelsPerPoint = max(1, min(2, (Provider.current == .ollama ? 960 : 1300) / max(f.width, f.height)))
        let d = Sight.display(at: f.center), scale = snap.pixelsPerPoint
        async let seen = within(2.5) { await Sight.readScreen(d, region: f) }
        snap.imageDataURL = (try? await Sight.picture(display: d, region: f, scale: scale)).flatMap { Sight.jpeg($0, quality: 0.75) }
        for t in (await seen ?? []).prefix(110) {
            snap.elements.append(ScreenElement(id: snap.elements.count + 1, role: "seen text", label: String(t.text.prefix(70)), frame: t.frame, element: nil))
        }
        return snap
    }

    /// Windows of other apps you can see, so nothing on screen is a blind spot.
    private static func otherWindows(besides pid: pid_t?, on area: CGRect) -> [(app: String, title: String, frame: CGRect)] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var out: [(app: String, title: String, frame: CGRect)] = []
        for w in list where (w[kCGWindowLayer as String] as? Int) == 0 {
            guard let p = w[kCGWindowOwnerPID as String] as? pid_t, p != pid, p != ProcessInfo.processInfo.processIdentifier,
                  let b = w[kCGWindowBounds as String] as? NSDictionary, let f = CGRect(dictionaryRepresentation: b),
                  f.width > 80, f.height > 60, f.intersects(area) else { continue }
            out.append((w[kCGWindowOwnerName as String] as? String ?? "", w[kCGWindowName as String] as? String ?? "", f.intersection(area)))
            if out.count == 6 { break }
        }
        return out
    }

    private static func displayFor(_ frame: CGRect?) -> CGDirectDisplayID {
        guard let f = frame else { return CGMainDisplayID() }
        var ids = [CGDirectDisplayID](repeating: 0, count: 8)
        var count: UInt32 = 0
        CGGetDisplaysWithPoint(f.center, 8, &ids, &count)
        return count > 0 ? ids[0] : CGMainDisplayID()
    }

    // MARK: Screenshot

    static func capture(display: CGDirectDisplayID, pixelsPerPoint: CGFloat) async -> String? {
        do { return try await Sight.picture(display: display, scale: pixelsPerPoint).flatMap { Sight.jpeg($0) } } catch {
            Log.write("capture failed: \(error)")
            Sight.forget()
            return nil
        }
    }

    // MARK: Accessibility tree

    static let actionable: Set<String> = [
        "AXButton", "AXLink", "AXTextField", "AXTextArea", "AXSearchField", "AXCheckBox", "AXRadioButton",
        "AXPopUpButton", "AXMenuButton", "AXComboBox", "AXMenuItem", "AXTab", "AXDisclosureTriangle",
        "AXSlider", "AXIncrementor", "AXSwitch", "AXSegmentedControl", "AXDockItem",
    ]
    static let roleNames: [String: String] = [
        "AXButton": "button", "AXLink": "link", "AXTextField": "textfield", "AXTextArea": "textarea",
        "AXSearchField": "search", "AXCheckBox": "checkbox", "AXRadioButton": "radio", "AXPopUpButton": "popup",
        "AXMenuButton": "menubutton", "AXComboBox": "combobox", "AXMenuItem": "menuitem", "AXTab": "tab",
        "AXDisclosureTriangle": "disclosure", "AXSlider": "slider", "AXSwitch": "switch", "AXCell": "cell",
        "AXRow": "row", "AXImage": "image", "AXStaticText": "text", "AXHeading": "heading",
    ]

    static func collectElements(pid: pid_t?) -> (String, [ScreenElement]) {
        guard let pid, AX.trusted else { return ("", []) }
        let app = AX.app(pid)
        if let id = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier,
           Browser.bundleIDs.contains(id) || id.contains("electron") || id.contains("Slack") || id.contains("Discord") {
            AX.enableWebAccessibility(pid)
        }
        guard let window = AX.element(app, kAXFocusedWindowAttribute) ?? AX.element(app, kAXMainWindowAttribute) else { return ("", []) }
        let title: String = AX.attr(window, kAXTitleAttribute) ?? ""
        var bounds = AX.frame(window) ?? .infinite
        let deadline = Date().addingTimeInterval(0.8)
        var out: [ScreenElement] = []
        var texts = 0
        var visited = 0

        func label(_ el: AXUIElement, _ role: String) -> String {
            for key in [kAXTitleAttribute, kAXDescriptionAttribute, "AXPlaceholderValue", kAXValueAttribute, kAXHelpAttribute] {
                if let s: String = AX.attr(el, key) {
                    let t = s.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
                    if !t.isEmpty { return String(t.prefix(70)) }
                }
            }
            if role == "AXTextField" || role == "AXTextArea" || role == "AXSearchField" { return "" }
            return ""
        }

        func walk(_ el: AXUIElement, depth: Int) {
            visited += 1
            if depth > 45 || out.count >= 160 || visited > 4000 || Date() > deadline { return }
            let role: String = AX.attr(el, kAXRoleAttribute) ?? ""
            if let f = AX.frame(el), f.width >= 3, f.height >= 3 {
                if !f.intersects(bounds) && role != "AXMenuItem" { return }   // offscreen subtree
                var keep = actionable.contains(role)
                if !keep && (role == "AXStaticText" || role == "AXHeading") && texts < 40 { keep = true; texts += 1 }
                if !keep && (role == "AXCell" || role == "AXRow" || role == "AXImage"),
                   AX.actions(el).contains(kAXPressAction as String) { keep = true }
                if keep {
                    let l = label(el, role)
                    let isField = ["AXTextField", "AXTextArea", "AXSearchField", "AXComboBox"].contains(role)
                    if !l.isEmpty || isField || role == "AXButton" {
                        out.append(ScreenElement(id: out.count + 1, role: roleNames[role] ?? role.replacingOccurrences(of: "AX", with: "").lowercased(),
                                                 label: l, frame: f, element: el))
                    }
                    if role == "AXStaticText" || role == "AXLink" || role == "AXButton" { return }
                }
            }
            for child in AX.children(el) { walk(child, depth: depth + 1) }
        }
        walk(window, depth: 0)
        // Floating panels, dialogs and palettes are separate windows.
        for w in (AX.attr(app, kAXWindowsAttribute) as [AXUIElement]?) ?? [] where !CFEqual(w, window) && Date() < deadline {
            guard (AX.attr(w, kAXMinimizedAttribute) as Bool?) != true, let f = AX.frame(w), f.width > 20,
                  // A second document window hidden behind this one isn't on screen.
                  (AX.attr(w, kAXSubroleAttribute) as String?) != "AXStandardWindow" || !bounds.contains(f.center) else { continue }
            bounds = f
            walk(w, depth: 0)
            bounds = AX.frame(window) ?? .infinite
        }
        return (title, out)
    }
}
