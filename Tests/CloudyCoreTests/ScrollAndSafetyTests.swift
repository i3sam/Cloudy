import XCTest
@testable import CloudyCore

final class ScrollPlannerTests: XCTestCase {
    func testDefaultScrollIsSlowAndAboutOneScreen() {
        let plan = ScrollPlanner.plan(ScrollRequest(direction: .down), viewportHeight: 900)
        XCTAssertEqual(Double(plan.total), 900 * 0.8, accuracy: 900 * 0.8 * 0.02)
        XCTAssertGreaterThanOrEqual(plan.duration, 0.5)
        XCTAssertLessThanOrEqual(plan.duration, 0.9)
        XCTAssertLessThan(Double(plan.total), 900, "default scroll must stay under one viewport")
    }

    func testFastScrollIsFastAndFar() {
        let plan = ScrollPlanner.plan(ScrollRequest(direction: .down, amount: .fast), viewportHeight: 900)
        XCTAssertGreaterThanOrEqual(Double(plan.total), 900 * 2)
        XCTAssertLessThanOrEqual(plan.duration, 0.7)
    }

    func testLittleScroll() {
        let plan = ScrollPlanner.plan(ScrollRequest(direction: .down, amount: .little), viewportHeight: 900)
        XCTAssertLessThan(plan.total, 400)
        XCTAssertGreaterThan(plan.total, 200)
    }

    func testUpIsNegative() {
        let plan = ScrollPlanner.plan(ScrollRequest(direction: .up), viewportHeight: 800)
        XCTAssertLessThan(plan.total, 0)
        XCTAssertTrue(plan.frames.allSatisfy { $0 <= 0 })
    }

    func testRepeats() {
        let plan = ScrollPlanner.plan(ScrollRequest(direction: .down, times: 3), viewportHeight: 800)
        XCTAssertEqual(plan.repeats, 3)
        XCTAssertGreaterThan(plan.repeatPause, 0.2)
    }

    func testEaseInOutShape() {
        // Small at the start and end, biggest in the middle — like a real swipe.
        let d = ScrollPlanner.easedDeltas(distance: 720, duration: 0.7)
        let mid = d.count / 2
        XCTAssertLessThan(d.first!, d[mid])
        XCTAssertLessThan(d.last!, d[mid])
        XCTAssertEqual(d.reduce(0, +), 720)
        // No frame jumps more than ~6% of the distance: smooth, not a jerk.
        XCTAssertLessThanOrEqual(Double(d.max()!), 720 * 0.065)
    }
}

final class SafetyTests: XCTestCase {
    func testRiskyClicksNeedConfirmation() {
        if case .allow = Safety.checkClick(label: "Send", role: "AXButton") { XCTFail("Send must confirm") }
        if case .allow = Safety.checkClick(label: "Delete forever", role: "AXButton") { XCTFail("Delete must confirm") }
        if case .allow = Safety.checkClick(label: "Place order", role: "AXButton") { XCTFail("Order must confirm") }
        XCTAssertEqual(Safety.checkClick(label: "Compose", role: "AXButton"), .allow)
        XCTAssertEqual(Safety.checkClick(label: "Search flights", role: "AXButton"), .allow)
        XCTAssertEqual(Safety.checkClick(label: "Sender preferences and more settings for the whole account here", role: "AXStaticText"), .allow)
    }

    func testPasswordFields() {
        XCTAssertNotEqual(Safety.checkType(role: "AXSecureTextField", subrole: nil), .allow)
        XCTAssertEqual(Safety.checkType(role: "AXTextField", subrole: nil), .allow)
    }

    func testKeys() {
        XCTAssertNotEqual(Safety.checkKeys("return", appName: "Messages"), .allow)
        XCTAssertEqual(Safety.checkKeys("return", appName: "Safari"), .allow)
        XCTAssertNotEqual(Safety.checkKeys("cmd+return", appName: "Mail"), .allow)
    }
}

final class MemoryTests: XCTestCase {
    func testRememberAndRelevance() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let m = MemoryStore(directory: dir)
        m.remember("User prefers aisle seats on flights")
        m.remember("Work email is on Gmail")
        m.remember("User prefers aisle seats on flights")
        XCTAssertEqual(m.facts.count, 2)
        XCTAssertEqual(m.relevant(to: "book flights to tokyo").first?.text, "User prefers aisle seats on flights")
        let reloaded = MemoryStore(directory: dir)
        XCTAssertEqual(reloaded.facts.count, 2)
        reloaded.forgetAll()
        XCTAssertEqual(MemoryStore(directory: dir).facts.count, 0)
    }
}

final class SendingAlwaysAsksTests: XCTestCase {
    func testReturnInAnyChatAsks() {
        for place in ["\u{200E}WhatsApp — “Sam”", "Discord", "Messages", "Google Chrome — “Inbox” — https://mail.google.com/mail/u/0",
                      "Google Chrome — “Chats” — https://www.instagram.com/direct/t/1", "Safari — “X” — https://x.com/messages/1", "Safari — “WhatsApp” — https://web.whatsapp.com"] {
            XCTAssertNotEqual(Safety.checkKeys("return", appName: place), .allow, place)
        }
        XCTAssertEqual(Safety.checkKeys("return", appName: "Google Chrome — “Google” — https://www.google.com"), .allow)
    }
}
