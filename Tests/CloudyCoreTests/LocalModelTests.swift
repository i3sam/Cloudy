import XCTest
@testable import CloudyCore

final class LocalModelTests: XCTestCase {
    private func mac(_ gb: Double, _ chip: String) -> Machine { Machine(chip: chip, memoryGB: gb, gpuGB: gb * (gb > 36 ? 0.75 : 0.67)) }

    func testPicksForEachMac() {
        for (gb, chip, want) in [(8.0, "Apple M1", nil), (16, "Apple M2", "ministral-3:3b"), (24, "Apple M4", "ministral-3:8b"), (24, "Apple M4 Pro", "gemma4:12b-it-qat"),
                                 (32, "Apple M4", "gemma4:26b-a4b-it-qat"), (48, "Apple M4 Pro", "qwen3.6:35b-a3b"), (64, "Apple M3 Max", "qwen4:35b-a3b"),
                                 (128, "Apple M5 Max", "qwen4:35b-a3b")] as [(Double, String, String?)] {
            XCTAssertEqual(mac(gb, chip).best?.id, want, "\(chip) \(gb)")
        }
    }
    func testAlwaysLeavesRoomForYou() {
        for gb in [8.0, 16, 18, 24, 32, 36, 48, 64, 96, 128, 192, 512] {
            for m in LocalModel.all where mac(gb, "Apple M5 Max").fits(m) { XCTAssertGreaterThanOrEqual(gb - m.memoryGB, max(10, gb * 0.3), "\(m.id) on \(gb)") }
        }
    }
    func testTheBiggestIsOfferedButNotForcedOn() {
        let big = LocalModel.named("qwen3.5:122b")!
        XCTAssertTrue(mac(128, "Apple M5 Max").fits(big)); XCTAssertFalse(mac(96, "Apple M3 Ultra").fits(big))
        XCTAssertNotEqual(mac(512, "Apple M3 Ultra").best, big)
    }
    func testStepsDownWhenMemoryIsBusy() {
        let m = mac(128, "Apple M5 Max"), have = ["qwen4:35b-a3b", "ministral-3:3b", "llama3:8b"]
        XCTAssertEqual(m.choose(from: have, freeGB: 90)?.id, "qwen4:35b-a3b")
        XCTAssertEqual(m.choose(from: have, freeGB: 20)?.id, "ministral-3:3b")
        XCTAssertNil(m.choose(from: ["llama3:8b"], freeGB: 90))
    }
    func testShowsOnlyWhatIsWorthHaving() {
        XCTAssertEqual(mac(128, "Apple M5 Max").suggestions.map(\.id), ["qwen4:35b-a3b", "qwen3.5:122b", "qwen3.6:35b-a3b"])
        XCTAssertEqual(mac(48, "Apple M4 Pro").suggestions.map(\.id), ["qwen3.6:35b-a3b", "gemma4:26b-a4b-it-qat"])
        XCTAssertEqual(mac(32, "Apple M4").suggestions.map(\.id), ["gemma4:26b-a4b-it-qat"])
        XCTAssertEqual(mac(16, "Apple M2").suggestions.count, 1); XCTAssertFalse(mac(16, "Apple M2").isGoodForLocalAI)
        XCTAssertTrue(mac(8, "Apple M1").suggestions.isEmpty)
        for gb in [8.0, 16, 24, 32, 48, 64, 128, 512] { let m = mac(gb, "Apple M5 Max"); XCTAssertTrue(m.suggestions.allSatisfy(m.fits)); XCTAssertLessThanOrEqual(m.suggestions.count, 3) }
    }
}

final class NameMatchTests: XCTestCase {
    private func pick(_ n: String, _ items: [(String, String)], field: Bool = false, browser: Bool = false) -> String? {
        let all = items.map { (role: $0.0, label: $0.1) }
        return NameMatch.best(n, in: all, field: field, inBrowser: browser).map { all[$0].label }
    }
    func testFindsWhatIsMeant() {
        let page = [("radio", "youngboy blackball - YouTube"), ("search", "youngboy blackball"), ("text", "About 1,000 results"), ("button", "Filters"),
                    ("link", "NBA YoungBoy - Black Ball (Official Video) 3 minutes, 2 seconds"), ("link", "Billiards black ball rules"), ("button", "Share"), ("button", "Start")]
        XCTAssertEqual(pick("nba youngboy blackball", page, browser: true), page[4].1)
        XCTAssertEqual(pick("Share", page), "Share"); XCTAssertEqual(pick("the filters button", page), "Filters")
        XCTAssertNil(pick("art", page)); XCTAssertNil(pick("Subscribe", page))
        XCTAssertEqual(pick("Send", [("button", "Send later"), ("button", "Send")]), "Send")
        XCTAssertEqual(pick("search", [("button", "Search"), ("search", "Search or type a URL"), ("textfield", "Title")], field: true), "Search or type a URL")
        XCTAssertNil(pick("Title", [("textfield", "Title")]))
    }
}

final class ChatGPTModelTests: XCTestCase {
    func testUsesOnlyWhatTheAccountHas() {
        let free: [[String: Any]] = [["model": "gpt-5.6-luna", "isDefault": false], ["model": "gpt-6-luna", "isDefault": true, "inputModalities": ["text", "image"], "serviceTiers": [[String: Any]]()]]
        XCTAssertEqual(ChatGPTModel.pick(from: free), ChatGPTModel(id: "gpt-6-luna", fast: false))
        XCTAssertEqual(ChatGPTModel.pick(from: free, chosen: "gpt-6.1-terra")?.id, "gpt-6-luna")
        XCTAssertEqual(ChatGPTModel.pick(from: free, chosen: "gpt-5.6-luna")?.id, "gpt-5.6-luna")
        let paid = free + [["model": "gpt-6.1-terra", "serviceTiers": [["id": "priority"]]]]
        XCTAssertEqual(ChatGPTModel.pick(from: paid), ChatGPTModel(id: "gpt-6.1-terra", fast: true))
        XCTAssertNil(ChatGPTModel.pick(from: []))
        XCTAssertNil(ChatGPTModel.pick(from: [["model": "text-only", "inputModalities": ["text"]]]))
    }
}

final class SituationTests: XCTestCase {
    func testTabTitles() {
        let t = OpenTab(browser: "Google Chrome", title: "Blackball • YoungBoy - Audio playing - Memory usage - 212 MB")
        XCTAssertEqual(t.title, "Blackball • YoungBoy"); XCTAssertTrue(t.sound)
        let quiet = OpenTab(browser: "Google Chrome", title: "Inbox - Mail - Memory usage - 90 MB")
        XCTAssertEqual(quiet.title, "Inbox - Mail"); XCTAssertFalse(quiet.sound)
    }
    func testFindsTheTabMeant() {
        let tabs = [OpenTab(browser: "C", title: "blackball - YouTube"), OpenTab(browser: "C", title: "Spotify – Web Player: Music for everyone"),
                    OpenTab(browser: "C", title: "Lofi - YouTube - Audio playing")]
        XCTAssertEqual(Situation.tab("Spotify", in: tabs), 1)
        XCTAssertEqual(Situation.tab("blackball", in: tabs), 0)
        XCTAssertEqual(Situation.tab("YouTube", in: tabs), 2, "the one making sound wins")
        XCTAssertNil(Situation.tab("Gmail", in: tabs))
    }
    func testTheOnePlayingIsNeverLeftOut() {
        var tabs = (0..<60).map { OpenTab(browser: "C", title: "Page \($0)") }
        tabs.append(OpenTab(browser: "C", title: "My song - Audio playing"))
        let s = Situation.text(front: "C", apps: ["C", "Spotify"], tabs: tabs, playing: ["C"])
        XCTAssertTrue(s.contains("“My song” (playing sound)")); XCTAssertTrue(s.contains("more")); XCTAssertTrue(s.contains("Also open: Spotify"))
    }
    func testButtonsThatPlayOrPause() {
        XCTAssertEqual(Playback.meaning("Pause (k)"), false); XCTAssertEqual(Playback.meaning("Pause keyboard shortcut k"), false)
        XCTAssertEqual(Playback.meaning("Play"), true); XCTAssertNil(Playback.meaning("Play Blinding Lights")); XCTAssertNil(Playback.meaning("Play/Pause"))
    }
    func testOnlyPressesWhenNeeded() {
        let playing = [("button", "Play", 200.0), ("button", "Pause", 900.0)].map { (role: $0.0, label: $0.1, y: $0.2) }
        XCTAssertEqual(Playback.move(play: true, playing), .already, "a video that started by itself is left alone")
        XCTAssertEqual(Playback.move(play: false, playing), .press(1))
        let stopped = [("button", "Play", 200.0), ("button", "Play", 900.0), ("link", "Pause", 950.0)].map { (role: $0.0, label: $0.1, y: $0.2) }
        XCTAssertEqual(Playback.move(play: true, stopped), .press(1), "the player at the bottom, not the playlist")
        XCTAssertEqual(Playback.move(play: false, stopped), .already)
        XCTAssertEqual(Playback.move(play: true, []), .notFound)
    }
    func testWhatWasAsked() {
        XCTAssertEqual(Playback.asked("play the song i guess and pause the song playing on spotify"), [true, false])
        XCTAssertEqual(Playback.asked("open the play store"), []); XCTAssertEqual(Playback.asked("what is playing"), [])
    }
    func testKnowsWhenItMustReadTheResults() {
        XCTAssertTrue(Playback.mustRead("find usb c cables on amazon and open the cheapest one"))
        XCTAssertFalse(Playback.mustRead("open a new tab and search reddit for keyboards"))
    }
    func testNeverLearnsToPlayByOpeningAPage() {
        XCTAssertFalse(SkillStore.canLearn("play my song on spotify in chrome", [.url("https://open.spotify.com")]))
        XCTAssertTrue(SkillStore.canLearn("open notifications", [.click(label: "Notifications", role: "link")]))
    }
}
