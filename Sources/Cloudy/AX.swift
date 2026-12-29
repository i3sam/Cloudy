import AppKit
import ApplicationServices

/// Thin, safe wrappers around the Accessibility API.
enum AX {
    static var trusted: Bool { AXIsProcessTrusted() }

    static func promptTrust() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func app(_ pid: pid_t) -> AXUIElement {
        let el = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(el, 0.35)
        return el
    }

    /// Cloudy's own windows. macOS answers questions about them right here, on the thread that asks, while the window is drawing: that crashes.
    /// So nothing in Cloudy may ever read Cloudy.
    static func isOurs(_ el: AXUIElement) -> Bool {
        var p: pid_t = 0
        return AXUIElementGetPid(el, &p) == .success && p == getpid()
    }

    static var frontApp: NSRunningApplication? { NSWorkspace.shared.frontmostApplication }

    /// The name of whatever is under this point (or of the button around it).
    static func label(at p: CGPoint) -> String? {
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(p.x), Float(p.y), &hit) == .success else { return nil }
        for _ in 0..<3 {
            guard let el = hit else { return nil }
            for k in [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute] {
                if let t: String = attr(el, k), !t.isEmpty { return t }
            }
            hit = element(el, kAXParentAttribute)
        }
        return nil
    }

    static func attr<T>(_ el: AXUIElement, _ name: String) -> T? {
        var v: CFTypeRef?
        guard !isOurs(el), AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success else { return nil }
        return v as? T
    }

    static func element(_ el: AXUIElement, _ name: String) -> AXUIElement? {
        var v: CFTypeRef?
        guard !isOurs(el), AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success, let v,
              CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    static func children(_ el: AXUIElement) -> [AXUIElement] {
        var v: CFTypeRef?
        guard !isOurs(el), AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &v) == .success,
              let arr = v as? [AXUIElement] else { return [] }
        return arr
    }

    static func frame(_ el: AXUIElement) -> CGRect? {
        var pv: CFTypeRef?, sv: CFTypeRef?
        guard !isOurs(el), AXUIElementCopyAttributeValue(el, kAXPositionAttribute as CFString, &pv) == .success,
              AXUIElementCopyAttributeValue(el, kAXSizeAttribute as CFString, &sv) == .success,
              let pv, let sv else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        AXValueGetValue(pv as! AXValue, .cgPoint, &p)
        AXValueGetValue(sv as! AXValue, .cgSize, &s)
        return CGRect(origin: p, size: s)
    }

    static func actions(_ el: AXUIElement) -> [String] {
        var names: CFArray?
        guard !isOurs(el), AXUIElementCopyActionNames(el, &names) == .success, let arr = names as? [String] else { return [] }
        return arr
    }

    @discardableResult
    static func perform(_ el: AXUIElement, _ action: String) -> Bool {
        // No answer in time means it was delivered but the app is busy with it (a dialog opened): pressing again would do it twice.
        !isOurs(el) && [.success, .cannotComplete].contains(AXUIElementPerformAction(el, action as CFString))
    }

    /// A stuck app must not hold us up: by default macOS waits 6 s per question.
    static func limitWaiting() { AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 1) }

    /// Asks a web page (Chrome, Safari, and apps built on them like Discord and Slack) for the elements on screen containing `text`.
    /// It's the search VoiceOver uses: the page does the looking, so size doesn't matter. Nil if it can't.
    static func search(_ page: AXUIElement, _ text: String, limit: Int = 40) -> [AXUIElement]? {
        let q: [String: Any] = ["AXSearchKey": "AXAnyTypeSearchKey", "AXSearchText": text, "AXResultsLimit": limit,
                                "AXDirection": "AXDirectionNext", "AXVisibleOnly": true, "AXImmediateDescendantsOnly": false]
        var v: CFTypeRef?
        guard !isOurs(page), AXUIElementCopyParameterizedAttributeValue(page, "AXUIElementsForSearchPredicate" as CFString, q as CFDictionary, &v) == .success else { return nil }
        return v as? [AXUIElement]
    }

    @discardableResult
    static func set(_ el: AXUIElement, _ name: String, _ value: CFTypeRef) -> Bool {
        !isOurs(el) && AXUIElementSetAttributeValue(el, name as CFString, value) == .success
    }

    /// The focused window of the frontmost app (global, top-left origin).
    static func focusedWindowFrame() -> CGRect? {
        guard let pid = frontApp?.realPID else { return nil }
        let a = app(pid)
        if let w = element(a, kAXFocusedWindowAttribute) ?? element(a, kAXMainWindowAttribute), let f = frame(w) { return f }
        return listedWindow(pid)?.frame
    }

    /// Some apps (Discord) tell nothing about themselves: macOS still knows where their front window is.
    static func listedWindow(_ pid: pid_t) -> (frame: CGRect, title: String)? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        for w in list where w[kCGWindowOwnerPID as String] as? pid_t == pid && w[kCGWindowLayer as String] as? Int == 0 {
            guard let b = w[kCGWindowBounds as String] as? [String: Any], let r = CGRect(dictionaryRepresentation: b as CFDictionary), r.width > 120, r.height > 80 else { continue }
            return (r, w[kCGWindowName as String] as? String ?? "")
        }
        return nil
    }

    /// The front window's title, whoever knows it.
    static var frontTitle: String {
        guard let pid = frontApp?.realPID else { return "" }
        return element(app(pid), kAXFocusedWindowAttribute).flatMap { attr($0, kAXTitleAttribute) } ?? listedWindow(pid)?.title ?? ""
    }

    static func focusedElementRole() -> String? {
        guard let pid = frontApp?.realPID else { return nil }
        guard let f = element(app(pid), kAXFocusedUIElementAttribute) else { return nil }
        return attr(f, kAXRoleAttribute)
    }

    /// The name or placeholder of the text box you're typing in.
    /// Whether typing would go anywhere: the focused control takes text.
    static func focusIsEditable() -> Bool {
        guard let pid = frontApp?.realPID, let el = element(app(pid), kAXFocusedUIElementAttribute) else { return false }
        let role: String = attr(el, kAXRoleAttribute) ?? ""
        if ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"].contains(role) { return true }
        var can: DarwinBoolean = false
        return !isOurs(el) && AXUIElementIsAttributeSettable(el, kAXSelectedTextRangeAttribute as CFString, &can) == .success && can.boolValue && role != "AXWebArea"
    }

    static func focusedLabel() -> String? {
        guard let pid = frontApp?.realPID, let f = element(app(pid), kAXFocusedUIElementAttribute) else { return nil }
        for k in ["AXPlaceholderValue", kAXDescriptionAttribute, kAXTitleAttribute] { if let t: String = attr(f, k), !t.isEmpty { return t } }
        return nil
    }

    /// Chrome / Electron only build their web accessibility tree when asked.
    static func enableWebAccessibility(_ pid: pid_t) {
        let a = app(pid)
        set(a, "AXManualAccessibility", kCFBooleanTrue)
        set(a, "AXEnhancedUserInterface", kCFBooleanTrue)
    }
}

extension NSRunningApplication {
    /// macOS reports process −1 for apps that restart themselves through an updater (Discord).
    /// Then the owner of the app's front window is the real one.
    var realPID: pid_t {
        let p = processIdentifier
        if p > 0 { return p }
        let key = bundleIdentifier ?? localizedName ?? ""
        if let c = PIDs.known(key) { return c }
        guard let name = localizedName,
              let list = CGWindowListCopyWindowInfo([.excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
              let q = list.first(where: { ($0[kCGWindowOwnerName as String] as? String) == name && ($0[kCGWindowLayer as String] as? Int) == 0 })?[kCGWindowOwnerPID as String] as? pid_t else { return p }
        PIDs.remember(key, q)
        Log.write("\(name): real process is \(q)")
        return q
    }
}

private enum PIDs {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var map: [String: pid_t] = [:]
    static func known(_ key: String) -> pid_t? {
        lock.withLock { map[key].flatMap { kill($0, 0) == 0 ? $0 : nil } }
    }
    static func remember(_ key: String, _ pid: pid_t) { lock.withLock { map[key] = pid } }
}

extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }
}
