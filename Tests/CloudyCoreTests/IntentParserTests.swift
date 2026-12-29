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
        XCTAssertEqual(p("search lofi music on youtube and play the first video"), [.playVideo("lofi music")])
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
    func testSearchHappensWhereYouAre() {
        let civic = "https://www.youtube.com/results?search_query=honda%20civic"
        XCTAssertEqual(p("open youtube.com then search for Honda Civic"), [.openURL(civic)])
        XCTAssertEqual(p("Open youtube.com, then search for Honda Civic."), [.openURL(civic)])
        XCTAssertEqual(p("go to youtube and search honda civic"), [.openURL(civic)])
        XCTAssertEqual(p("open a new tab and go to youtube and search for honda civic"), [.newTab, .openURL(civic)])
        XCTAssertEqual(p("open chrome and search for honda civic"), [.openApp("chrome"), .search("honda civic")])
        XCTAssertEqual(p("open google and search for honda civic"), [.openURL("https://www.google.com"), .search("honda civic")])
        // No shortcut for these: the AI does them.
        XCTAssertNil(p("open spotify and search for daft punk"))
        XCTAssertNil(p("open cars.com then search for honda civic"))
        XCTAssertEqual(IntentParser.searchURL(onSite: "https://m.youtube.com/watch?v=1", "a&b"), "https://www.youtube.com/results?search_query=a%26b")
        XCTAssertNil(IntentParser.searchURL(onSite: "https://notyoutube.com", "x"))
    }
    func testFindAndPlayHoweverItsSaid() {
        let q = "nba youngboy song blackball"
        XCTAssertEqual(p("open google chrome search for youtube then uhh go search for like that nba youngboy song, Blackball, play it aswell I guess"), [.openApp("google chrome"), .playVideo(q)])
        XCTAssertEqual(p("Open a new tab, go to YouTube, and play Honda Civic Type R review"), [.newTab, .playVideo("honda civic type r review")])
        XCTAssertEqual(p("open youtube and play jazz"), [.playVideo("jazz")])
        XCTAssertEqual(p("play blinding lights on youtube"), [.playVideo("blinding lights")])
        XCTAssertEqual(p("Go to youtube.com, search for lofi beats and then click on the first video"), [.playVideo("lofi beats")])
        XCTAssertEqual(p("play like a prayer on youtube in a new tab"), [.newTab, .playVideo("like a prayer")])
        XCTAssertEqual(p("search youtube for call me maybe"), [.openURL("https://www.youtube.com/results?search_query=call%20me%20maybe")])
        XCTAssertEqual(VideoRequest.parse("search for lofi beats and play it", onYouTube: true), [.playVideo("lofi beats")])
        // Not about playing a video, or more than that.
        for s in ["open youtube", "play it on youtube", "play music", "play the first one", "search for youtube tutorials", "play jazz", "pause youtube", "play"] {
            XCTAssertNil(VideoRequest.parse(s), s)
        }
        XCTAssertNil(VideoRequest.parse("open youtube, play jazz and turn the volume down"))
        XCTAssertNil(VideoRequest.parse("open youtube and subscribe to honda"))
    }
    func testANewTabIsANewTab() {
        XCTAssertEqual(p("open a new tab and go to youtube"), [.newTab, .openURL("https://www.youtube.com")])
    }
    func testEasyStepsHappenAtOnce() {
        let g = IntentParser.headStart("Open a new tab, go to gmail and find the invoice from Dana")
        XCTAssertEqual(g?.first, [.newTab, .openURL("https://mail.google.com")]); XCTAssertEqual(g?.rest, "find the invoice from Dana")
        let v = IntentParser.headStart("open youtube, play jazz and turn the volume down")
        XCTAssertEqual(v?.first, [.playVideo("jazz")]); XCTAssertEqual(v?.rest, "turn the volume down")
        XCTAssertNil(IntentParser.headStart("write a note saying hello and send it"))
        XCTAssertNil(IntentParser.headStart("type hello and send it"))
        XCTAssertNil(IntentParser.headStart("open youtube"))
    }
    func testTopVideoAndShortList() {
        let page = #"{"adSlotRenderer":{"x":1}},{"videoRenderer":{"videoId":"abc_DEF-123","thumbnail":{},"title":{"runs":[{"text":"Honda \"Civic\" \u0026 more"}]}}}"#
        let v = VideoRequest.top(in: page); XCTAssertEqual(v?.id, "abc_DEF-123"); XCTAssertEqual(v?.title, "Honda \"Civic\" & more")
        XCTAssertNil(VideoRequest.top(in: "<html>consent</html>"))
        let items = [("text", "Hello"), ("button", "Back"), ("button", "Back"), ("button", ""), ("link", "Honda Civic 2026"), ("search", "")].map { (role: $0.0, label: $0.1) }
        XCTAssertEqual(ShortList.pick(items, task: "play the honda one", limit: 2), [4, 5])
        XCTAssertEqual(ShortList.pick(items, task: "", limit: 10), [0, 1, 4, 5])
    }
    func testLongRequestsAreSplit() {
        XCTAssertEqual(TaskParts.split("open youtube, search for honda civic, then play the first video and turn it up"),
                       ["open youtube", "search for honda civic", "play the first video", "turn it up"])
        XCTAssertEqual(TaskParts.split("Find the invoice from Dana. Add it to my notes and tell me the total").count, 3)
        XCTAssertFalse(TaskParts.isLong("write a note about salt and pepper"))
        XCTAssertFalse(TaskParts.isLong("search for rock and roll"))
        XCTAssertEqual(TaskParts.brief("open my mail"), "")
    }
    func testTabInANamedBrowser() {
        XCTAssertEqual(p("open a new tab in chrome"), [.openApp("chrome"), .newTab])
        XCTAssertEqual(p("Open a new tab in Google Chrome."), [.openApp("chrome"), .newTab])
        XCTAssertEqual(p("new tab in safari"), [.openApp("safari"), .newTab])
        XCTAssertEqual(p("close this tab in the browser"), [.closeTab])
        XCTAssertEqual(p("open youtube in chrome"), [.openURL("https://www.youtube.com")])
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

final class TypeDescribedTextTests: XCTestCase {
    func testDescribedTextGoesToAI() {
        for s in ["Type a message, wishing her happy New Year, 2027", "type a note saying I'll be late", "type a short reply telling him thanks",
                  "Type an email to Sam about the invoice", "type out a quick message to my mom asking if she's home", "type a poem about the sea"] {
            XCTAssertNil(IntentParser.parse(s), s)
            XCTAssertTrue(IntentParser.looksLikeRequest(s), s)
        }
    }
    func testExactTextIsStillTyped() {
        XCTAssertEqual(IntentParser.parse("type a new message"), [.typeText("a new message")])
        XCTAssertEqual(IntentParser.parse("type the cat sat on the mat"), [.typeText("the cat sat on the mat")])
        XCTAssertEqual(IntentParser.parse("type happy new year 2027"), [.typeText("happy new year 2027")])
        XCTAssertEqual(IntentParser.parse("type see you at the post office"), [.typeText("see you at the post office")])
    }
}

final class SearchHereTests: XCTestCase {
    func testSearchingThisSiteIsNotAWebSearch() {
        for s in ["search this site for Felix Baumgartner", "look for the invoice in this folder", "search the page for prices", "search for Sam in this chat"] {
            XCTAssertNil(IntentParser.parse(s), s); XCTAssertTrue(IntentParser.looksLikeRequest(s), s)
        }
        XCTAssertEqual(IntentParser.parse("search for flights to rome"), [.search("flights to rome")])
        XCTAssertEqual(IntentParser.parse("find prices on this page"), [.find("prices")])
    }
}

final class UnfinishedTests: XCTestCase {
    func testWaitsForTheRest() {
        for s in ["go to tab", "open a new", "go to the", "Hey, switch to tab number"] { XCTAssertTrue(IntentParser.soundsUnfinished(s), s) }
        for s in ["go to tab 4", "open a new tab", "new", "scroll down", "close this tab"] { XCTAssertFalse(IntentParser.soundsUnfinished(s), s) }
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

    /// No "Cloudy" needed for a request; everyday talk still isn't one.
    func testRequestsNeedNoName() {
        for t in ["Find flights to Tokyo next Friday", "Can you summarize this page", "Send an email to my teacher", "What's the capital of Peru", "How do you delete a page in Word",
                  "Open the first email", "Reply saying I'll be late", "Write a note about tomorrow", "Give me a summary of this", "Tell me what this says", "Like the first post"] { XCTAssertTrue(IntentParser.isRequest(t), t) }
        for t in ["What are you doing", "Do you want some tea", "Where are we going", "Give me a second", "Call me when you get home", "Like I said before", "Look at him", "Did she call",
                  "Tell him I said hi", "Stop it", "I went there yesterday", "Yeah that's funny", "Are you coming tonight"] { XCTAssertFalse(IntentParser.isRequest(t), t) }
    }

    func testWaitsForTheRestOfTheSentence() {
        for t in ["Open a new", "Send it to the", "Write a note called", "Make a new"] { XCTAssertFalse(IntentParser.soundsFinished(t), t); XCTAssertTrue(IntentParser.soundsUnfinished(t), t) }
        XCTAssertTrue(IntentParser.soundsFinished("Find flights to Tokyo"))
        XCTAssertEqual(Wake.split("Clouddy open Notes").rest, "open Notes")
    }

    /// 28 December 2026: a conversation ending in "just cut" pressed Cut in the app in front.
    func testTalkEndingInACommandIsntOne() {
        XCTAssertNil(IntentParser.parse("You don't need me, either It's just you go to the website. and just cut"))
        XCTAssertNil(IntentParser.parse("So then he told me about the whole thing. Go back"))
        XCTAssertNotNil(IntentParser.parse("That's nice. Go back"))
        XCTAssertNotNil(IntentParser.parse("I was telling him about the whole thing. Cloudy, go back"))
    }
}
