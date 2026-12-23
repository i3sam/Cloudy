import XCTest
@testable import CloudyCore

final class IntentParserTests: XCTestCase {
    func p(_ s: String) -> [Intent]? { IntentParser.parse(s) }

    func testNewTabVariants() {
        for s in ["open a new tab", "Open a new tab.", "new tab", "open new tab", "hey cloudy open a new tab please",
                  "can you open a new tab", "open another tab", "Cloudy, new tab!"] {
            XCTAssertEqual(p(s), [.newTab], s)
        }
    }

    func testTabsAndNavigation() {
        XCTAssertEqual(p("close this tab"), [.closeTab])
        XCTAssertEqual(p("reopen the last closed tab"), [.reopenTab])
        XCTAssertEqual(p("next tab"), [.nextTab])
        XCTAssertEqual(p("go to the previous tab"), [.previousTab])
        XCTAssertEqual(p("go back"), [.back])
        XCTAssertEqual(p("refresh the page"), [.reload])
        XCTAssertEqual(p("zoom in"), [.zoomIn])
    }

    func testWebsites() {
        XCTAssertEqual(p("go to youtube"), [.openURL("https://www.youtube.com")])
        XCTAssertEqual(p("open gmail"), [.openURL("https://mail.google.com")])
        XCTAssertEqual(p("open apple.com"), [.openURL("https://apple.com")])
        XCTAssertEqual(p("open a new tab and go to youtube"), [.openURL("https://www.youtube.com")])
        XCTAssertEqual(p("search for cheap flights to tokyo"), [.search("cheap flights to tokyo")])
        XCTAssertEqual(p("search lofi music on youtube"), [.openURL("https://www.youtube.com/results?search_query=lofi%20music")])
    }

    func testApps() {
        XCTAssertEqual(p("open spotify"), [.openApp("spotify")])
        XCTAssertEqual(p("launch visual studio code"), [.openApp("visual studio code")])
        XCTAssertEqual(p("open the calculator app"), [.openApp("calculator")])
        XCTAssertEqual(p("quit spotify"), [.quitApp("spotify")])
        XCTAssertEqual(p("quit this app"), [.quitApp(nil)])
        XCTAssertEqual(p("switch to safari"), [.switchTo("safari")])
        XCTAssertEqual(p("minimize this window"), [.minimize])
        XCTAssertEqual(p("go full screen"), [.fullScreen])
    }

    func testSystem() {
        XCTAssertEqual(p("volume up"), [.volumeUp])
        XCTAssertEqual(p("turn the volume down"), [.volumeDown])
        XCTAssertEqual(p("set volume to 40"), [.setVolume(40)])
        XCTAssertEqual(p("mute"), [.mute])
        XCTAssertEqual(p("turn on dark mode"), [.darkMode(true)])
        XCTAssertEqual(p("light mode"), [.darkMode(false)])
        XCTAssertEqual(p("pause the music"), [.playPause])
        XCTAssertEqual(p("next song"), [.nextTrack])
        XCTAssertEqual(p("take a screenshot"), [.screenshot])
    }

    func testEditing() {
        XCTAssertEqual(p("copy that"), [.copy])
        XCTAssertEqual(p("select all"), [.selectAll])
        XCTAssertEqual(p("press command t"), [.pressKeys("cmd+t")])
        XCTAssertEqual(p("press enter"), [.pressKeys("return")])
        XCTAssertEqual(p("Type Hello World"), [.typeText("Hello World")])
    }

    func testScrolling() {
        XCTAssertEqual(p("scroll"), [.scroll(ScrollRequest(direction: .down, amount: .page))])
        XCTAssertEqual(p("scroll down"), [.scroll(ScrollRequest(direction: .down, amount: .page))])
        XCTAssertEqual(p("scroll up"), [.scroll(ScrollRequest(direction: .up, amount: .page))])
        XCTAssertEqual(p("scroll down a little"), [.scroll(ScrollRequest(direction: .down, amount: .little))])
        XCTAssertEqual(p("scroll down fast"), [.scroll(ScrollRequest(direction: .down, amount: .fast))])
        XCTAssertEqual(p("scroll quickly"), [.scroll(ScrollRequest(direction: .down, amount: .fast))])
        XCTAssertEqual(p("go to the bottom of the page"), [.scroll(ScrollRequest(direction: .down, amount: .edge))])
        XCTAssertEqual(p("scroll to the bottom"), [.scroll(ScrollRequest(direction: .down, amount: .edge))])
        XCTAssertEqual(p("back to top"), [.scroll(ScrollRequest(direction: .up, amount: .edge))])
        XCTAssertEqual(p("scroll down 3 times"), [.scroll(ScrollRequest(direction: .down, amount: .page, times: 3))])
        XCTAssertEqual(p("scroll down twice"), [.scroll(ScrollRequest(direction: .down, amount: .page, times: 2))])
        XCTAssertEqual(p("keep scrolling"), [.scroll(ScrollRequest(direction: .down, amount: .continuous))])
        XCTAssertEqual(p("stop scrolling"), [.stopScrolling])
        // Default scroll is never fast and never jumps to the bottom.
        XCTAssertNotEqual(p("scroll down")?.first, .scroll(ScrollRequest(direction: .down, amount: .fast)))
    }

    func testNotInstant() {
        // These need the AI agent.
        for s in ["reply to the email from dana saying I'm in", "scroll to the pricing section",
                  "find me flights to tokyo next friday and book the cheapest", "what's on my screen",
                  "play the new taylor swift album on spotify"] {
            XCTAssertNil(p(s), s)
        }
    }

    func testStop() {
        XCTAssertEqual(p("stop"), [.stop])
        XCTAssertEqual(p("Cancel."), [.stop])
    }
}

final class NewCommandTests: XCTestCase {
    func p(_ s: String) -> [Intent]? { IntentParser.parse(s) }

    func testGoToTabNumber() {
        XCTAssertEqual(p("go to tab 3"), [.goToTab(3)])
        XCTAssertEqual(p("Go to tab three"), [.goToTab(3)])
        XCTAssertEqual(p("tab 5"), [.goToTab(5)])
        XCTAssertEqual(p("switch to the second tab"), [.goToTab(2)])
        XCTAssertEqual(p("go to the last tab"), [.goToTab(0)])
        XCTAssertEqual(p("previous tab"), [.previousTab])
    }

    func testUnfinishedCommandsNeverFire() {
        XCTAssertNil(p("go to the"))
        XCTAssertNil(p("open the"))
        XCTAssertNil(p("go to"))
        XCTAssertNil(p("search for"))
        // More than a search: the AI does these.
        XCTAssertNil(p("Look up cumulonimbus clouds and find out how tall they can get"))
        XCTAssertNil(p("search lofi music on youtube and play the first video"))
        XCTAssertEqual(p("search for rock and roll"), [.search("rock and roll")])
        XCTAssertEqual(p("search for show and tell"), [.search("show and tell")])
        XCTAssertNil(p("open my"))
        XCTAssertEqual(p("turn dark mode on"), [.darkMode(true)])
        XCTAssertEqual(p("copy this"), [.copy])
    }

    func testAgainIsIgnored() {
        XCTAssertEqual(p("open chrome again"), [.openApp("chrome")])
    }

    func testReplies() {
        XCTAssertEqual(p("Reply saying I'm on my way"), [.reply("I'm on my way")])
        XCTAssertEqual(p("reply to her saying See you at 5"), [.reply("See you at 5")])
        XCTAssertEqual(p("Tell her I'll call later"), [.reply("I'll call later")])
        XCTAssertNil(p("reply to her"))
        XCTAssertNil(p("reply"))
    }
}

final class SoundAlikeTests: XCTestCase {
    func testTabSoundAlikes() {
        XCTAssertEqual(IntentParser.parse("go to tab for"), [.goToTab(4)])
        XCTAssertEqual(IntentParser.parse("tab to"), [.goToTab(2)])
        XCTAssertEqual(IntentParser.parse("Go to tab 4."), [.goToTab(4)])
    }
}

final class ScrollWordingTests: XCTestCase {
    func testDirectionAnywhere() {
        XCTAssertEqual(IntentParser.parse("scroll a little up"), [.scroll(ScrollRequest(direction: .up, amount: .little))])
        XCTAssertEqual(IntentParser.parse("scroll up a little"), [.scroll(ScrollRequest(direction: .up, amount: .little))])
        XCTAssertEqual(IntentParser.parse("scroll up"), [.scroll(ScrollRequest(direction: .up))])
        XCTAssertEqual(IntentParser.parse("scroll fast up"), [.scroll(ScrollRequest(direction: .up, amount: .fast))])
    }
    func testBareScrollWaitsForDirection() {
        XCTAssertEqual(IntentParser.settleDelay(for: "scroll"), 0.75)
        XCTAssertEqual(IntentParser.settleDelay(for: "scroll a little"), 0.75)
        XCTAssertEqual(IntentParser.settleDelay(for: "scroll up"), 0.3)
        XCTAssertEqual(IntentParser.settleDelay(for: "go to the bottom"), 0.3)
        XCTAssertEqual(IntentParser.settleDelay(for: "new tab"), 0.3)
        XCTAssertEqual(IntentParser.settleDelay(for: "open spotify"), 0.6)
        XCTAssertNil(IntentParser.settleDelay(for: "go to the"))
    }
}

final class ClickTests: XCTestCase {
    func testClickByName() {
        XCTAssertEqual(IntentParser.parse("click on Downloads"), [.click("Downloads")])
        XCTAssertEqual(IntentParser.parse("press the Sign in button"), [.click("Sign in")])
        XCTAssertEqual(IntentParser.parse("press enter"), [.pressKeys("return")])
        XCTAssertNil(IntentParser.parse("click on"))
    }
}

final class PartialPhraseTests: XCTestCase {
    func testPartialOpenWaits() {
        XCTAssertNil(IntentParser.parse("open a new"))
        XCTAssertNil(IntentParser.parse("open another"))
        XCTAssertEqual(IntentParser.parse("open a new tab"), [.newTab])
    }
}

final class SafetyAndWebTests: XCTestCase {
    func p(_ s: String) -> [Intent]? { IntentParser.parse(s) }
    func testClosingABarNeverQuits() {
        XCTAssertEqual(p("close the search bar"), [.pressKeys("esc")])
        XCTAssertEqual(p("close this popup"), [.pressKeys("esc")])
        XCTAssertEqual(p("dismiss"), [.pressKeys("esc")])
    }
    func testOpenOnHereMeansWebsite() {
        XCTAssertEqual(p("You open discord on here"), [.openURL("https://discord.com/app")])
        XCTAssertEqual(p("open discord in chrome"), [.openURL("https://discord.com/app")])
        XCTAssertEqual(p("go to discord"), [.openURL("https://discord.com/app")])
        XCTAssertEqual(p("open discord"), [.openApp("discord")])
        XCTAssertEqual(p("now open spotify"), [.openApp("spotify")])
    }
    func testQuitIsRisky() {
        XCTAssertEqual(Safety.checkClick(label: "Save and Quit", role: "AXButton"), .confirm("Click “Save and Quit”?"))
    }
}

final class QuitSafetyTests: XCTestCase {
    func testLoneCloseDoesNothing() {
        XCTAssertNil(IntentParser.parse("close"))
        XCTAssertNil(IntentParser.parse("Close."))
        XCTAssertNil(IntentParser.parse("close it"))
    }
    func testQuitStillWorks() {
        XCTAssertEqual(IntentParser.parse("quit"), [.quitApp(nil)])
        XCTAssertEqual(IntentParser.parse("close this app"), [.quitApp(nil)])
        XCTAssertEqual(IntentParser.parse("quit chrome"), [.quitApp("chrome")])
        XCTAssertEqual(IntentParser.parse("close this tab"), [.closeTab])
    }
}

final class TypeIntoFieldTests: XCTestCase {
    func testTypeIntoNamedFieldGoesToAI() {
        XCTAssertNil(IntentParser.parse("type see you soon in the message box"))
        XCTAssertNil(IntentParser.parse("type hello into the search field"))
        XCTAssertEqual(IntentParser.parse("type hello world"), [.typeText("hello world")])
    }
}

final class MishearingTests: XCTestCase {
    func testTubMeansTab() { XCTAssertEqual(IntentParser.parse("close the tub"), [.closeTab]) }
    func testClosedMeansClose() {
        XCTAssertEqual(IntentParser.parse("Closed Reddit."), [.quitApp("reddit")])
        XCTAssertEqual(IntentParser.parse("Clothes, Reddit."), [.quitApp("reddit")])
    }
    func testSaidTwice() { XCTAssertEqual(IntentParser.parse("Open YouTube Open YouTube."), IntentParser.parse("open youtube")) }
}

final class HandsFreeTests: XCTestCase {
    func p(_ s: String) -> [Intent]? { IntentParser.parse(s) }
    func testVolume() {
        XCTAssertEqual(p("Put my MacBook volume to hundred."), [.setVolume(100)])
        XCTAssertEqual(p("Increase my laptop's volume"), [.volumeUp])
        XCTAssertEqual(p("can you increase the volume of my laptop"), [.volumeUp])
        XCTAssertEqual(p("increase the volume to 70%"), [.setVolume(70)])
        XCTAssertEqual(p("set the volume to twenty five percent"), [.setVolume(25)])
        XCTAssertEqual(p("volume to a hundred"), [.setVolume(100)])
        XCTAssertEqual(p("max volume"), [.setVolume(100)])
        XCTAssertEqual(p("increase volume by 20"), [.changeVolume(20)])
        XCTAssertEqual(p("lower my volume a bit"), [.volumeDown])
        XCTAssertEqual(p("turn it up"), [.volumeUp])
        XCTAssertNil(p("lower the volume of the youtube video"))
    }
    func testInfo() {
        XCTAssertEqual(p("What's the time?"), [.info(.time)])
        XCTAssertEqual(p("what time is it"), [.info(.time)])
        XCTAssertEqual(p("What's the weather?"), [.info(.weather(nil))])
        XCTAssertEqual(p("what's the weather like today"), [.info(.weather(nil))])
        XCTAssertEqual(p("what's the weather in new york"), [.info(.weather("new york"))])
        XCTAssertEqual(p("how much battery do i have"), [.info(.battery)])
        XCTAssertNil(p("what's written on the screen"))
    }
    func testRoomTalkIsIgnored() {
        XCTAssertFalse(IntentParser.looksLikeRequest("charging. At that time, it was Mac... It was atom roser, you know"))
        XCTAssertFalse(IntentParser.looksLikeRequest("Still failing. Our next open in Utah."))
        XCTAssertFalse(IntentParser.looksLikeRequest("Beast."))
        for s in ["Send it here.", "Send it.", "Paste the text", "Uh Play the first video", "What's written on the screen?"] { XCTAssertTrue(IntentParser.looksLikeRequest(s), s) }
    }
    func testLastSentence() {
        XCTAssertEqual(p("It's nice. Open YouTube"), p("open youtube"))
        XCTAssertNil(p("Write hello to Sam. Open YouTube"))
    }
    func testWakeWordIsFullyRemoved() {
        XCTAssertEqual(Wake.split("cloudive, write good morning").rest, "write good morning")
        XCTAssertEqual(Wake.split("Hey Cloudy, open Chrome").rest, "open Chrome")
        XCTAssertFalse(Wake.split("clouds are nice").woke)
        for heard in ["cloudy", "cloudie", "cloudi", "cloud dive", "clouddive", "cloud if", "cloudif", "cloud e", "clowdy", "klaudie", "clawed"] {
            XCTAssertEqual(Wake.split("hey \(heard), open Chrome").rest, "open Chrome", heard)
        }
    }
}

final class CursorCommandTests: XCTestCase {
    func p(_ s: String) -> [Intent]? { IntentParser.parse(s) }
    func testMisheardTab() {
        XCTAssertEqual(p("Go on tap two."), [.goToTab(2)])
        XCTAssertEqual(p("go on tab 3"), [.goToTab(3)])
        XCTAssertEqual(p("Play, go on YouTube."), p("open youtube"))
        XCTAssertEqual(p("scroll to the top"), [.scroll(ScrollRequest(direction: .up, amount: .edge))])
    }
    func testBrightness() {
        XCTAssertEqual(p("increase the brightness"), [.brightness(.by(15))])
        XCTAssertEqual(p("set my screen brightness to 40 percent"), [.brightness(.set(40))])
        XCTAssertEqual(p("dim the screen"), [.brightness(.by(-15))])
    }
    func testItStillMeansTheVolume() {
        func after(_ s: String, _ i: Intent) -> [Intent]? { p(IntentParser.continuing(s, after: i)) }
        XCTAssertEqual(after("Put it to hundred percent.", .volumeUp), [.setVolume(100)])
        XCTAssertEqual(after("a bit more", .volumeDown), [.volumeDown])
        XCTAssertEqual(after("turn it up", .brightness(.set(20))), [.brightness(.by(15))])
        XCTAssertEqual(after("50", .volumeUp), [.setVolume(50)])
        XCTAssertEqual(after("open chrome", .volumeUp), p("open chrome"))
        XCTAssertEqual(IntentParser.continuing("Put it to hundred percent.", after: .newTab), "Put it to hundred percent.")
    }
    func testTabIsSite() {
        XCTAssertEqual(IntentParser.siteName(forHome: "https://www.youtube.com"), "youtube")
        XCTAssertEqual(IntentParser.siteName(forHome: "https://mail.google.com"), "gmail")
        XCTAssertNil(IntentParser.siteName(forHome: "https://www.youtube.com/watch?v=1"))
        XCTAssertTrue(IntentParser.tab("(3) Lofi beats - YouTube - Audio playing", isSite: "youtube"))
        XCTAssertTrue(IntentParser.tab("YouTube", isSite: "youtube"))
        XCTAssertFalse(IntentParser.tab("youtube - Google Search", isSite: "youtube"))
        XCTAssertFalse(IntentParser.tab("How YouTube works - Wikipedia", isSite: "youtube"))
        XCTAssertTrue(IntentParser.tab("My post : r/macapps", isSite: "reddit"))
    }
    func testNoShortcutNamesOnTheBar() {
        XCTAssertEqual(IntentParser.plain("cmd+2"), "Tab 2")
        XCTAssertFalse(IntentParser.plain("cmd+opt+j").contains("+"))
    }
}
