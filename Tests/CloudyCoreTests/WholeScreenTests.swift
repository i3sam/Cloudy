import XCTest
@testable import CloudyCore

final class WholeScreenTests: XCTestCase {
    func t(_ s: String, _ x: Double = 0, _ y: Double = 0) -> SeenText { SeenText(s, CGRect(x: x, y: y, width: 60, height: 14)) }

    func testFindsWordsOnScreen() {
        let screen = [t("Create new", 10, 10), t("Open"), t("Recent files"), t("Learn"), t("Open", 300, 300)]
        XCTAssertEqual(ScreenMatch.find("create new", in: screen)?.frame.minX, 10)
        XCTAssertEqual(ScreenMatch.find("the create new button", in: screen)?.text, "Create new")
        XCTAssertNil(ScreenMatch.find("open", in: screen), "two equal matches: the AI decides")
        XCTAssertNil(ScreenMatch.find("export", in: screen))
        XCTAssertNil(ScreenMatch.find("the", in: screen))
        XCTAssertEqual(ScreenMatch.find("sign up", in: [t("Signup")])?.text, "Signup")
    }
    func testDoesntRepeatWhatTheAppDescribes() {
        let known: [(label: String, frame: CGRect)] = [("Save file", CGRect(x: 0, y: 0, width: 70, height: 20))]
        XCTAssertEqual(ScreenMatch.extra([t("Save"), t("Layers", 400, 0)], besides: known).map(\.text), ["Layers"])
    }
    func testStrokes() {
        XCTAssertNil(StrokePath.points([1, 2]))
        XCTAssertNil(StrokePath.points([1, 2, 3]))
        let p = StrokePath.points([0, 0, 100, 0, 100, 100])!
        let s = StrokePath.sample(p, count: 20)
        XCTAssertEqual(s.count, 20)
        XCTAssertEqual(s.last, CGPoint(x: 100, y: 100))
        XCTAssertEqual(s[9], CGPoint(x: 100, y: 0))
        XCTAssertLessThanOrEqual(StrokePath.duration([.zero, CGPoint(x: 90000, y: 0)]), 2.5)
        XCTAssertEqual(StrokePath.sample([.zero, .zero], count: 5).count, 2)
    }
    func testMenus() {
        let file = ["New…", "New from Template…", "Open…", "Save", "Save As…", "Export"]
        XCTAssertEqual(MenuMatch.index(of: "new", in: file), 0)
        XCTAssertEqual(MenuMatch.index(of: "Save As", in: file), 4)
        XCTAssertNil(MenuMatch.index(of: "Print", in: file))
    }
    func testGuides() {
        XCTAssertTrue(AppGuide.text(app: "Adobe Illustrator 2027", url: nil)!.contains("ellipse"))
        XCTAssertTrue(AppGuide.text(app: "Google Chrome", url: "https://www.instagram.com/p/1")!.hasPrefix("Instagram"))
        XCTAssertTrue(AppGuide.text(app: "Discord", url: nil)!.hasPrefix("Discord"))
        XCTAssertNil(AppGuide.text(app: "Google Chrome", url: "https://notreddit.com/"))
        XCTAssertNil(AppGuide.text(app: "Preview", url: nil))
    }
    func testScreenCommandsNeedNoName() {
        for s in ["Click create new", "Open a new canvas.", "Make a new artboard", "draw a circle in the middle", "Can you click on the save button", "press create", "Open my notifications"] {
            XCTAssertTrue(IntentParser.isScreenCommand(s), s)
        }
        for s in ["Yeah, yeah", "What are you doing", "Open the door", "Make me a sandwich", "See, now, those are using", "it was mac you know the institute gave us a small one", "close to the window"] {
            XCTAssertFalse(IntentParser.isScreenCommand(s), s)
        }
    }
    func testLearnsOnlySafeRepeatableThings() {
        XCTAssertTrue(SkillStore.canLearn("open my notifications", [.click(label: "Open notifications", role: "button")]))
        XCTAssertTrue(SkillStore.canLearn("open the layers panel", [.menu(["Window", "Layers"])]))
        XCTAssertFalse(SkillStore.canLearn("play the first song", [.click(label: "Hello", role: "link")]))
        XCTAssertFalse(SkillStore.canLearn("open the video", [.click(label: "Cat video 12", role: "link")]))
        XCTAssertFalse(SkillStore.canLearn("send the message", [.click(label: "Send message", role: "button")]))
        XCTAssertFalse(SkillStore.canLearn("open notifications", [.click(label: "Inbox", role: "button"), .click(label: "Notifications", role: "button")]), "a detour")
        XCTAssertFalse(SkillStore.canLearn("post it", [.keys("return")]))
        XCTAssertFalse(SkillStore.canLearn("delete my account", [.click(label: "Delete account", role: "button")]))
    }
    func testSkillStoreRemembersPerPlace() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let s = SkillStore(directory: dir)
        let place = SkillStore.place(app: "Google Chrome", url: "https://www.reddit.com/r/mac")
        XCTAssertEqual(place, "reddit.com")
        XCTAssertTrue(s.learn("Open my notifications.", place: place, steps: [.click(label: "Open notifications", role: "button")]))
        let again = SkillStore(directory: dir)
        XCTAssertTrue(again.knows("cloudy open the notifications"))
        XCTAssertNotNil(again.find("open notifications", place: "reddit.com"))
        XCTAssertNil(again.find("open notifications", place: "instagram.com"))
        again.forget(again.all[0])
        XCTAssertFalse(SkillStore(directory: dir).knows("open notifications"))
        XCTAssertTrue(ScreenMatch.sameControl("Notifications, 3 unread", as: "Notifications"))
        XCTAssertFalse(ScreenMatch.sameControl("Turn off notifications", as: "Notifications"))
    }

    func testNothingIsPostedByAccident() {
        func asks(_ v: Safety.Verdict) -> Bool { v != .allow }
        let ig = "Google Chrome — “Instagram” — https://www.instagram.com/p/abc"
        let rd = "Google Chrome — “r/mac” — https://www.reddit.com/r/mac"
        XCTAssertTrue(asks(Safety.checkKeys("return", appName: ig, field: "Add a comment…")))
        XCTAssertTrue(asks(Safety.checkKeys("return", appName: ig)))
        XCTAssertTrue(asks(Safety.checkKeys("return", appName: "Discord", field: "Message #search-help")))
        XCTAssertTrue(asks(Safety.checkKeys("return", appName: "Discord")))
        XCTAssertFalse(asks(Safety.checkKeys("return", appName: "Discord", field: "Where would you like to go?")))
        XCTAssertFalse(asks(Safety.checkKeys("return", appName: rd, field: "Search Reddit")))
        XCTAssertTrue(asks(Safety.checkClickAfterTyping(label: "Comment", place: rd)))
        XCTAssertTrue(asks(Safety.checkClickAfterTyping(label: nil, place: ig)))
        XCTAssertFalse(asks(Safety.checkClickAfterTyping(label: nil, place: "Adobe Illustrator — “Untitled-1”")))
        XCTAssertTrue(asks(Safety.checkClick(label: "Post", role: "button")))
    }

    func testUsageLimitIsShort() {
        let raw = "You’ve hit your usage limit. Upgrade to Pro (https://chatgpt.com/explore/pro), visit https://chatgpt.com/settings/usage to purchase more credits or try again at 5:01 PM."
        XCTAssertEqual(UsageLimit.plain(raw), "Your AI account hit its usage limit. Try again at 5:01 PM. Quick commands still work.")
        XCTAssertNil(UsageLimit.plain("The connection was lost."))
    }

    func testSpokenMenuCommands() {
        let ai = [["File", "New…"], ["File", "New from Template…"], ["File", "Open…"], ["File", "Export", "Export As…"], ["Edit", "Paste"], ["Object", "Group"],
                  ["Select", "All"], ["Select", "Deselect"], ["View", "Perspective Grid", "Show Rulers"], ["View", "Rulers", "Show Rulers"], ["View", "Fit Artboard in Window"], ["Window", "Layers"], ["Object", "Path", "Join…"], ["Select", "Object", "Group"]]
        func m(_ s: String) -> String? { SpokenMenu.match(s, in: ai)?.joined(separator: ">") }
        XCTAssertEqual(m("open a new canvas"), "File>New…")
        XCTAssertEqual(m("Create a new blank document."), "File>New…")
        XCTAssertEqual(m("click file new"), "File>New…")
        XCTAssertEqual(m("deselect"), "Select>Deselect")
        XCTAssertEqual(m("show the rulers"), "View>Rulers>Show Rulers")
        XCTAssertEqual(m("hide the rulers"), "View>Rulers>Hide Rulers")
        XCTAssertNil(m("hide the grid"))
        XCTAssertEqual(m("fit artboard in window"), "View>Fit Artboard in Window")
        XCTAssertEqual(m("can you please export as"), "File>Export>Export As…")
        XCTAssertEqual(m("choose layers"), "Window>Layers")
        XCTAssertEqual(m("group"), "Object>Group")
        for other in ["draw a big star", "open a new tab", "make a new friend", "group these and colour them red", "layers of cake", "open instagram", "new", "what does deselect do"] where other != "new" {
            XCTAssertNil(m(other), other)
        }
        // Already on: never the lookalike in another submenu.
        let on = [["View", "Perspective Grid", "Show Grid"], ["View", "Hide Grid"], ["View", "Perspective Grid", "Show Rulers"], ["View", "Rulers", "Hide Rulers"]]
        XCTAssertEqual(SpokenMenu.match("show the grid", in: on), ["View", "Show Grid"])
        XCTAssertEqual(SpokenMenu.match("hide grid", in: on), ["View", "Hide Grid"])
        XCTAssertEqual(SpokenMenu.match("show rulers", in: on), ["View", "Rulers", "Show Rulers"])
        // No plain “New” in a browser: that's one for the AI, not “New Window”.
        XCTAssertNil(SpokenMenu.match("open a new document", in: [["File", "New Tab"], ["File", "New Window"]]))
    }
}
