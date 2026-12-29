import XCTest
@testable import CloudyCore

final class PhoneTests: XCTestCase {
    func testKnowsWhenYouMeanTheIPhone() {
        for t in ["Open Settings on my iPhone", "go to my iPhone", "Open iPhone Mirroring", "On my phone, open Instagram and like the first post", "what's the last message on my phone?", "check my iPhone's settings"] {
            XCTAssertTrue(PhoneCommand.mentionsPhone(t), t)
        }
        for t in ["search for a case for my iPhone", "I'm on the phone", "what's the price of the new iPhone", "send this to my phone", "open Settings", "open the iPhone page on my Mac"] {
            XCTAssertFalse(PhoneCommand.mentionsPhone(t), t)
        }
    }

    func testRequestThatStartsWithThePhone() {
        for t in ["on my iPhone, what iOS version do I have", "On my phone open Instagram and like the first post"] { XCTAssertTrue(IntentParser.looksLikeRequest(PhoneCommand.withoutPlace(t)), t) }
        XCTAssertFalse(IntentParser.looksLikeRequest(PhoneCommand.withoutPlace("on my phone I saw her yesterday")))
    }

    func testPlainPhoneCommands() {
        let cases: [(String, PhoneCommand?)] = [
            ("go to my iPhone", .show), ("Open iPhone Mirroring.", .show), ("show my phone", .show), ("open my iPhone", .show),
            ("Open Settings on my iPhone", .open("settings")), ("go to my iPhone and open WhatsApp", .open("whatsapp")), ("on my phone, open the Notes app", .open("notes")),
            ("go to the home screen on my iPhone", .home), ("scroll down on my iPhone", .scroll(ScrollRequest(direction: .down))),
            // More than one step: the AI does it.
            ("open Settings on my iPhone and turn on dark mode", nil), ("open the last message on my iPhone", nil), ("on my phone, open Instagram and like the first post", nil),
            // Not about the iPhone at all.
            ("open settings", nil), ("scroll down", nil), ("go home", nil),
        ]
        for (t, want) in cases { XCTAssertEqual(PhoneCommand.parse(t, inFront: false), want, t) }
    }

    func testWithTheIPhoneInFront() {
        XCTAssertEqual(PhoneCommand.parse("open Safari", inFront: true), .open("safari"))
        XCTAssertEqual(PhoneCommand.parse("go home", inFront: true), .home)
        XCTAssertEqual(PhoneCommand.parse("scroll up a little", inFront: true), .scroll(ScrollRequest(direction: .up, amount: .little)))
        XCTAssertNil(PhoneCommand.parse("open Safari on my Mac", inFront: true))
        XCTAssertNil(PhoneCommand.parse("open the first chat", inFront: true))
        XCTAssertNil(PhoneCommand.parse("volume up", inFront: true))
        XCTAssertTrue(PhoneCommand.needsLook(.back))
        XCTAssertFalse(PhoneCommand.needsLook(.volumeUp))
    }

    func testReadsTheConnectionScreens() {
        XCTAssertEqual(PhoneScreen.of(["iPhone in Use", "Lock your iPhone to connect.", "Try Again"]), .needsYou("Lock your iPhone, then ask me again"))
        XCTAssertEqual(PhoneScreen.of(["Connection Paused", "Resume"]), .press("resume"))
        XCTAssertEqual(PhoneScreen.of(["Connection Interrupted", "Try Again"]), .press("try again"))
        XCTAssertEqual(PhoneScreen.of(["Connecting to Sam’s iPhone"]), .waiting)
        XCTAssertEqual(PhoneScreen.of(["Touch\u{a0}ID or enter the Mac login for “sam” to continue."]), .needsYou("Use Touch ID or your Mac password for your iPhone, then ask me again"))
        XCTAssertEqual(PhoneScreen.of(["9:41", "Settings", "Bluetooth", "Off"]), .ready)
        XCTAssertEqual(PhoneScreen.of(Array(repeating: "Bluetooth Off", count: 20)), .ready)
    }

    func testPicksTheAppAndNotTheSearchBox() {
        let screen = CGRect(x: 100, y: 50, width: 320, height: 700)
        let icon = SeenText("Settings", CGRect(x: 130, y: 200, width: 50, height: 12)), box = SeenText("settings", CGRect(x: 140, y: 710, width: 60, height: 16))
        XCTAssertEqual(PhoneScreen.result("settings", in: [box, icon], screen: screen), icon)
        XCTAssertNil(PhoneScreen.result("settings", in: [box], screen: screen))
    }

    func testSeesWhichWayAListMoved() {
        func rows(_ dy: CGFloat) -> [SeenText] { ["General", "Display", "Battery"].enumerated().map { SeenText($1, CGRect(x: 0, y: 200 + CGFloat($0) * 40 + dy, width: 60, height: 14)) } }
        XCTAssertEqual(PhoneScreen.shift(from: rows(0), to: rows(-120)), 120)
        XCTAssertEqual(PhoneScreen.shift(from: rows(0), to: rows(120)), -120)
        XCTAssertNil(PhoneScreen.shift(from: rows(0), to: rows(0)))
    }

    func testAsksBeforeSendingOrCallingOnTheIPhone() {
        let phone = "iPhone Mirroring — “iPhone Mirroring”"
        XCTAssertNotEqual(Safety.checkKeys("return", appName: phone), .allow)
        XCTAssertEqual(Safety.checkKeys("return", appName: phone, field: "Search"), .allow)
        XCTAssertNotEqual(Safety.checkClickAfterTyping(label: nil, place: phone), .allow)
        XCTAssertNotEqual(Safety.checkTap(label: "Call", place: phone), .allow)
        XCTAssertNotEqual(Safety.checkTap(label: "FaceTime Video", place: phone), .allow)
        XCTAssertEqual(Safety.checkTap(label: "Calls", place: phone), .allow)
        XCTAssertEqual(Safety.checkTap(label: "Can you call me later today", place: phone), .allow)
        XCTAssertEqual(Safety.checkTap(label: "Call", place: "Google Chrome"), .allow)
        XCTAssertNotNil(AppGuide.text(app: "iPhone Mirroring", url: nil))
    }
}
