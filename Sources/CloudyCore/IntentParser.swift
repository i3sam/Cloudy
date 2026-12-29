import Foundation

/// Turns what the user said or typed into instant, local commands.
/// It only matches whole commands it is sure about; anything else goes to the AI agent.
public enum IntentParser {

    /// Parses a full utterance. Supports simple chains ("open a new tab and go to youtube").
    /// Returns nil when any part isn't an instant command (then the agent handles the whole thing).
    public static func parse(_ raw: String) -> [Intent]? {
        if let video = VideoRequest.parse(raw) { return video }
        if searchesThenActs(raw) { return nil }
        let text = clean(raw)
        guard !text.isEmpty else { return nil }
        if let there = tabInBrowser(text) { return there }
        if let one = parseOne(text, original: raw) { return [one] }
        if let last = lastSentence(raw) { return parse(last) }

        // Chains: split on "and then", "then", "and".
        let parts = text
            .replacingOccurrences(of: " and then ", with: "|")
            .replacingOccurrences(of: ", then ", with: "|")
            .replacingOccurrences(of: " then ", with: "|")
            .replacingOccurrences(of: " and ", with: "|")
            .split(separator: "|")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard parts.count > 1, parts.count <= 4 else { return nil }
        var out: [Intent] = []
        for p in parts {
            guard let i = parseOne(clean(p), original: p) else { return nil }
            // "Open YouTube, then search for Honda Civic" means on YouTube, not on Google.
            if case .search(let q) = i, let before = out.last, !namesTheWeb(p) {
                switch before {
                case .openURL(let site):
                    if isGoogle(site) { break }
                    // A site it can't search directly: the AI finds the search box.
                    guard let there = searchURL(onSite: site, q) else { return nil }
                    out.removeLast(); out.append(.openURL(there)); continue
                case .openApp(let app), .switchTo(let app):
                    if !browsers.contains(app.lowercased()) { return nil }
                default: break
                }
            }
            out.append(i)
        }
        return out
    }

    /// "Open a new tab in Chrome" is a tab command for that browser, not a website called "a new tab".
    static func tabInBrowser(_ t: String) -> [Intent]? {
        guard let r = t.range(of: #" (in|on) (my |the )?(google chrome|chrome|safari|arc|firefox|brave|edge|browser)$"#, options: .regularExpression),
              let tab = parseOne(String(t[..<r.lowerBound]), original: String(t[..<r.lowerBound])) else { return nil }
        switch tab {
        case .newTab, .closeTab, .reopenTab, .nextTab, .previousTab, .goToTab: break
        default: return nil
        }
        let name = t[r].split(separator: " ").drop { ["in", "on", "my", "the", "google"].contains($0) }.joined(separator: " ")
        return name == "browser" ? [tab] : [.openApp(name), tab]
    }

    /// "type a message wishing her happy new year" describes the words instead of giving them: the AI writes it.
    /// "type hello world" still types exactly that.
    static func describesText(_ t: String) -> Bool {
        matches(t, #"^type (out |up )?(me |her |him |them |us )?(a|an|the|my|another|some) ([a-z-]+ ){0,3}(message|text|note|reply|response|answer|email|e-mail|letter|comment|post|tweet|caption|paragraph|sentence|summary|list|poem|story|invitation|apology|greeting|bio|description)s?( (to|for) [a-z' ]{1,40}?)? (wishing|saying|telling|asking|thanking|inviting|reminding|letting|congratulating|apologi[sz]ing|explaining|describing|introducing|about|that|which|to|for|of|with|and)\b.+"#)
    }

    /// "Look up clouds and find out how tall they get" is a task for the AI, not one long web search.
    static func searchesThenActs(_ raw: String) -> Bool {
        matches(clean(raw), #"^(?:search|look up|google)\b.+\b(?:and|then) (?:then )?(?:find|tell|open|click|read|compare|summari[sz]e|show|give|write|copy|play|pick|choose|save|check|see) \w+"#)
    }

    /// The easy first steps of a longer request, done straight away, and what's left for the AI.
    /// "Open a new tab, go to gmail and find the invoice from Dana" → new tab and Gmail now; the AI only finds the invoice.
    public static func headStart(_ raw: String) -> (first: [Intent], rest: String)? {
        let parts = TaskParts.split(raw)
        guard parts.count > 1 else { return nil }
        for k in (1..<parts.count).reversed() {
            guard let i = parse(parts[..<k].joined(separator: " then ")), i.allSatisfy({ step in
                switch step {
                case .openApp, .openURL, .newTab, .newWindow, .goToTab, .nextTab, .previousTab, .search, .playVideo: return true
                default: return false
                }
            }) else { continue }
            return (i, parts[k...].joined(separator: ", then "))
        }
        return nil
    }

    /// How long to wait after the user stops talking before acting.
    /// Short for complete commands; longer when more words may follow ("scroll…" → "scroll up").
    /// Returns nil when this isn't an instant command.
    public static func settleDelay(for raw: String) -> Double? {
        guard let intents = parse(raw), let first = intents.first else { return nil }
        let t = clean(raw)
        switch first {
        case .scroll(let r):
            let saidDirection = t.range(of: #"\b(up|down|top|bottom|end)\b"#, options: .regularExpression) != nil
            return saidDirection || r.amount == .edge ? 0.3 : 0.75
        case .openApp, .openURL, .search, .playVideo, .reply, .typeText, .switchTo, .quitApp(.some), .find(.some), .setVolume, .changeVolume, .brightness, .info(.weather(.some)), .pressKeys:
            return 0.6
        case .goToTab:
            return 0.4
        default:
            return 0.3
        }
    }

    // MARK: - Normalising

    static let leadingFillers = [
        "hey cloudy", "hey cloudive", "ok cloudy", "okay cloudy", "cloudy", "cloudive",
        "hey", "ok", "okay", "um", "uh", "so", "please", "can you please", "could you please", "can you",
        "could you", "would you", "will you", "i want you to", "i want to", "i need you to", "go ahead and",
        "just", "now", "quickly", "let's", "lets", "you", "and", "also", "then", "alright", "all right", "okay so", "so now", "yo",
    ]
    static let trailingFillers = ["please", "for me", "now", "thanks", "thank you", "real quick", "again"]

    /// Words a finished command never ends on. "go to the…" means the user is still talking.
    static let danglingEnds: Set<String> = ["the", "a", "an", "to", "my", "for", "and", "of", "with", "at", "into", "some"]
    static let ordinals: [String: Int] = ["first": 1, "second": 2, "third": 3, "fourth": 4, "fifth": 5, "sixth": 6, "seventh": 7, "eighth": 8, "last": 0]

    public static func clean(_ raw: String) -> String {
        var s = raw.lowercased()
        s = s.replacingOccurrences(of: "’", with: "'")
        // Keep characters that matter for URLs; drop other punctuation.
        s = String(s.map { ch -> Character in
            if ch.isLetter || ch.isNumber || ch == " " || ch == "." || ch == "/" || ch == ":" || ch == "-" || ch == "'" || ch == "+" || ch == "%" { return ch }
            return " "
        })
        s = s.split(whereSeparator: { $0 == " " }).joined(separator: " ")
        // Trailing dot from dictation ("open a new tab.")
        while s.hasSuffix(".") { s.removeLast() }
        // Common mishearings: "close the tub", "closed reddit", "clothes reddit".
        s = s.replacingOccurrences(of: #"\b(the|this|that|a|new|next|last|previous|current) tub\b"#, with: "$1 tab", options: .regularExpression)
        // "go on tap two" = go to tab two.
        s = s.replacingOccurrences(of: #"\b(tap|tub|top) (number )?(\d|one|two|to|too|three|four|for|five|six|seven|eight|nine)$"#, with: "tab $3", options: .regularExpression)
        s = s.replacingOccurrences(of: #"^(play )?go (on to|onto|on|into|in) (?=\w)"#, with: "go to ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"^(closed|clothes|clothe|klaus) "#, with: "close ", options: .regularExpression)
        // Said twice ("open youtube. open youtube"): once is enough.
        let w = s.split(separator: " ").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".")) }
        if w.count >= 2, w.count % 2 == 0, Array(w[..<(w.count / 2)]) == Array(w[(w.count / 2)...]) {
            s = w[..<(w.count / 2)].joined(separator: " ")
        }
        var changed = true
        while changed {
            changed = false
            for f in leadingFillers where s == f || s.hasPrefix(f + " ") {
                s = String(s.dropFirst(f.count)).trimmingCharacters(in: .whitespaces)
                changed = true
            }
            for f in trailingFillers where s.hasSuffix(" " + f) {
                s = String(s.dropLast(f.count)).trimmingCharacters(in: .whitespaces)
                changed = true
            }
        }
        return s
    }

    // MARK: - Single commands

    static func parseOne(_ t: String, original: String) -> Intent? {
        if t.isEmpty { return nil }
        if let n = capture(t, #"^(?:go to |switch to |open |show |jump to )?(?:the )?tab (?:number )?(\w+)$"#), let i = number(n), (1...9).contains(i) {
            return .goToTab(i == 9 ? 0 : i)
        }
        if let last = t.split(separator: " ").last.map(String.init), t.contains(" "), danglingEnds.contains(last) { return nil }

        // Stop
        if matches(t, #"^(stop|cancel|never ?mind|abort|halt|wait stop|stop it|stop that)$"#) { return .stop }
        if matches(t, #"^(stop|quit) scrolling$"#) { return .stopScrolling }

        // Scrolling (checked early: "go to the bottom" etc.)
        if let s = parseScroll(t) { return .scroll(s) }

        // Tabs
        if matches(t, #"^(open |make |create |add |give me )?(a |one more )?new (browser )?tab$|^(open |add )?(another|one more) tab$"#) { return .newTab }
        if matches(t, #"^new tab$"#) { return .newTab }
        if matches(t, #"^close (this |the |that |current |the current )?tab$"#) { return .closeTab }
        if matches(t, #"^(reopen|re-open|restore|bring back|undo close) (the |that |my )?(last |closed |last closed )?tab$"#) { return .reopenTab }
        if matches(t, #"^(go to |switch to )?(the )?next tab$"#) { return .nextTab }
        if matches(t, #"^(go to |switch to )?(the )?(previous|prior) tab$"#) { return .previousTab }
        if let w = capture(t, #"^(?:go to |switch to |open |show |jump to )?(?:the )?(first|second|third|fourth|fifth|sixth|seventh|eighth|last) tab$"#),
           let i = ordinals[w] { return .goToTab(i) }

        // Replies in a chat ("reply saying I'm on my way", "tell her I'll call later")
        if let body = capture(t, #"^(?:reply|respond|answer|write back|text back)(?: to (?:her|him|them|this|that|it|the message))?(?: (?:saying|with|that|and say))? (.+)$"#),
           !["to her", "to him", "to them", "to this", "to that", "to it", "her", "him", "them", "back"].contains(body),
           !body.hasPrefix("to "),
           let text = originalSuffix(original, body) { return .reply(text) }
        if let body = capture(t, #"^(?:tell|text|message) (?:her|him|them) (?:that )?(.+)$"#), let text = originalSuffix(original, body) {
            return .reply(text)
        }

        // Navigation
        if matches(t, #"^(go )?back( a page| one page)?$|^previous page$"#) { return .back }
        if matches(t, #"^(go )?forward( a page| one page)?$"#) { return .forward }
        if matches(t, #"^(reload|refresh)( this| the)?( page| tab)?$"#) { return .reload }
        if matches(t, #"^zoom in$|^make (it|this|the text) bigger$"#) { return .zoomIn }
        if matches(t, #"^zoom out$|^make (it|this|the text) smaller$"#) { return .zoomOut }
        if let m = capture(t, #"^find (.+?) on (?:this|the) page$"#) { return .find(m) }
        if let m = capture(t, #"^find ((?!me |us |a |an |some |out )\w+(?: \w+){0,2})$"#) { return .find(m) }
        if matches(t, #"^find( on (this|the) page)?$"#) { return .find(nil) }

        // "search this site for…", "look up … here": the search box in front of you, not a web search. The AI finds it.
        if matches(t, #"^(search|look|google|find)\b.*\b((this|the) (site|website|page|app|channel|chat|list|folder|document|inbox)|in here|on here)\b"#),
           !matches(t, #"^find .+ on (this|the) page$"#), !matches(t, #"^find on (this|the) page$"#) { return nil }

        // Search
        if let q = capture(t, #"^(?:search|look up|google)(?: for)? (.+?) on youtube$"#) { return .openURL(siteSearch("youtube", q)) }
        if let q = capture(t, #"^(?:search|look up)(?: for)? (.+?) on (amazon|reddit|github|wikipedia)$"#),
           let site = capture(t, #" on (amazon|reddit|github|wikipedia)$"#) { return .openURL(siteSearch(site, q)) }
        if let q = capture(t, #"^(?:search(?: the web)?(?: for)?|google(?: for)?|look up|search google for) (.+)$"#) { return .search(q) }

        // Windows / apps (fixed phrases first)
        if matches(t, #"^(open |make )?(a )?new window$"#) { return .newWindow }
        if matches(t, #"^close (this |the |that )?window$"#) { return .closeWindow }
        if matches(t, #"^minimi[sz]e( this| the| it)?( window)?$"#) { return .minimize }
        if matches(t, #"^(go |make (it|this) |enter |switch to )?full ?screen( mode)?$"#) { return .fullScreen }
        if matches(t, #"^hide (this|it|the app|this app)$"#) { return .hideApp }
        if matches(t, #"^(open |show )?mission control$|^show (me )?all (my )?windows$"#) { return .missionControl }
        // A lone "close" is too easy to overhear: only "quit" or "close this app" mean the front app.
        if matches(t, #"^quit( this| the)?( app| application)?$"#) || matches(t, #"^close (this |the )?(app|application)$"#) { return .quitApp(nil) }
        if matches(t, #"^close( it| that| this| everything| all)?$"#) { return nil }

        // System
        if let v = volume(t) ?? brightness(t) ?? info(t) { return v }
        if matches(t, #"^mute( the)?( sound| volume| audio| it)?$"#) { return .mute }
        if matches(t, #"^unmute( the)?( sound| volume| audio| it)?$"#) { return .unmute }
        if matches(t, #"^((turn on|enable|switch to|go to|use) dark mode|dark mode( on)?|turn dark mode on)$"#) { return .darkMode(true) }
        if matches(t, #"^((turn off|disable) dark mode|dark mode off|turn dark mode off|(turn on|enable|switch to|go to|use) light mode|light mode( on)?)$"#) { return .darkMode(false) }
        if matches(t, #"^(play|pause|resume|unpause)( the)?( music| song| video| track| it| playback)?$|^play music$"#) { return .playPause }
        if matches(t, #"^(next|skip)( the| this)?( song| track| one)?$"#) { return .nextTrack }
        if matches(t, #"^(previous|last) (song|track)$|^go back a (song|track)$"#) { return .previousTrack }
        if matches(t, #"^(take a |take |grab a )?(screenshot|screen shot)$|^capture (the |my )?screen$"#) { return .screenshot }
        if matches(t, #"^lock( the| my)? (screen|computer|mac|laptop)$"#) { return .lockScreen }

        // Editing
        if matches(t, #"^copy( that| this| it| the selection)?$"#) { return .copy }
        if matches(t, #"^paste( that| this| it| the text| the link| what i copied| it here| that here| here)?$"#) { return .paste }
        if matches(t, #"^cut( that| this| it)?$"#) { return .cut }
        if matches(t, #"^undo( that| this| it)?$"#) { return .undo }
        if matches(t, #"^redo( that| this| it)?$"#) { return .redo }
        if matches(t, #"^select (all|everything)$"#) { return .selectAll }
        if matches(t, #"^save( this| it| the file| the document)?$"#) { return .save }
        if let k = capture(t, #"^(?:press|hit|tap)(?: the)?(?: key| keys)? (.+?)(?: key)?$"#), let keys = normaliseKeys(k) { return .pressKeys(keys) }
        if let name = capture(t, #"^(?:click|tap|press|hit|select|choose)(?: on)?(?: the)? (.+?)(?: button| link| item| option| icon)?$"#),
           name.split(separator: " ").count <= 5, !["it", "that", "this", "here", "there", "on", "the"].contains(name),
           let orig = originalSpan(original, name) {
            return .click(orig)
        }
        if matches(t, #"^type (out )?.+"#),
           // "type X in the message box" names a field: the AI finds it rather than typing wherever the focus is.
           !matches(t, #"\b(in|into|on) (the |this |that |my )?[a-z ]{0,20}\b(box|field|bar|input|area|form)$"#),
           !describesText(t) {
            // Keep the user's original casing for typed text.
            if let typed = originalTail(original, afterWord: "type") { return .typeText(typed) }
        }

        if matches(t, #"^(close|hide|dismiss|get rid of|exit) (the |this |that )?(search|find|search bar|find bar|search box|search field|popup|pop up|pop-up|dialog|menu|banner|overlay|notification|suggestions|dropdown|drop down)( bar| box| window)?$|^dismiss( it| this| that)?$"#) {
            return .pressKeys("esc")
        }
        // Go to a website or open an app ("open X", "go to X", "launch X")
        if let target = capture(t, #"^(?:open up|open|launch|start|run|go to|goto|visit|navigate to|take me to|pull up|load|bring up|show me|switch to|show) (?:the )?(.+?)(?: app| application| website| site| page)?$"#) {
            let verb = t.split(separator: " ").first.map(String.init) ?? ""
            var target = target
            var wantsWeb = false
            for suffix in [" on here", " in here", " here", " in chrome", " on chrome", " in the browser", " on the browser",
                           " in my browser", " in a new tab", " in this tab", " on the web", " online", " website", " web"] where target.hasSuffix(suffix) {
                target = String(target.dropLast(suffix.count)); wantsWeb = true; break
            }
            let goVerbs: Set<String> = ["go", "goto", "visit", "navigate", "take"]
            if let url = siteURL(target) {
                // "open spotify" may mean the app; let the runner pick (app if installed, else the site).
                if !wantsWeb && !goVerbs.contains(verb) && appsWithSites.contains(target) { return .openApp(target) }
                return .openURL(url)
            }
            if wantsWeb { return .openURL("https://www." + target.replacingOccurrences(of: " ", with: "") + ".com") }
            if target.contains(" ") && target.split(separator: " ").count > 4 { return nil }
            if ["tab", "a tab", "new tab", "window", "a new window", "it", "that", "this", "them", "up", "me"].contains(target) { return nil }
            if target.count < 2 { return nil }
            // "open a new…" / "open another…": more words are coming.
            if ["a new", "new", "another", "a", "an", "one more"].contains(target) || target.hasPrefix("a ") || target.hasPrefix("an ") { return nil }
            if verb == "switch" || verb == "show" { return .switchTo(target) }
            return .openApp(target)
        }
        if let target = capture(t, #"^(?:quit|close) (?:the )?(.+?)(?: app| application)?$"#), !["tab", "window", "this tab", "it", "that"].contains(target) {
            return .quitApp(target)
        }
        return nil
    }

    // MARK: - Scroll parsing

    static func parseScroll(_ t: String) -> ScrollRequest? {
        let scrollWord = t.contains("scroll") || t.hasPrefix("page down") || t.hasPrefix("page up")
        let edgeDown = matches(t, #"^(go |jump |take me |scroll |skip )?(all the way )?(down )?to the (very )?(bottom|end)( of (the|this) page)?$|^(scroll )?all the way down$|^bottom of (the )?page$"#)
        let edgeUp = matches(t, #"^(go |jump |take me |scroll |skip )?(all the way )?(up )?(back )?to the (very )?top( of (the|this) page)?$|^(scroll )?all the way up$|^back to (the )?top$|^top of (the )?page$"#)
        if edgeDown { return ScrollRequest(direction: .down, amount: .edge) }
        if edgeUp { return ScrollRequest(direction: .up, amount: .edge) }
        if t == "page down" { return ScrollRequest(direction: .down, amount: .page) }
        if t == "page up" { return ScrollRequest(direction: .up, amount: .page) }
        if matches(t, #"^keep (going|scrolling)( down| up)?$|^continue scrolling$"#) {
            return ScrollRequest(direction: t.contains(" up") ? .up : .down, amount: .continuous)
        }
        guard scrollWord else { return nil }
        // Must be a scroll command, not "scroll to the pricing section" (that needs the agent).
        let allowed = #"^(scroll|keep scrolling|scroll slowly|slowly scroll|auto ?scroll|continue scrolling)( (up|down))?( (up|down|a little|a little bit|a bit|a tad|slightly|a lot|fast|faster|quickly|quick|slowly|slow|more|further|again|some more|way down|way up|through (it|this|the page)|the page|this page|down the page|up the page|(\d+|one|two|three|four|five|six|seven|eight|nine|ten) times|twice|thrice|once))*$"#
        guard matches(t, allowed) else { return nil }
        let dir: ScrollDirection = t.range(of: #"\bup\b"#, options: .regularExpression) != nil ? .up : .down
        var amount: ScrollAmount = .page
        if matches(t, #"\b(a little|a bit|a tad|slightly|a little bit)\b"#) { amount = .little }
        if matches(t, #"\b(fast|faster|quickly|quick|a lot|way down|way up)\b"#) { amount = .fast }
        if matches(t, #"^keep scrolling|^continue scrolling|^auto ?scroll|scroll slowly through|slowly scroll through|through (it|this|the page)"#) { amount = .continuous }
        var times = 1
        if t.contains("twice") { times = 2 }
        if t.contains("thrice") { times = 3 }
        if let n = capture(t, #"\b(\d+|one|two|three|four|five|six|seven|eight|nine|ten) times\b"#) { times = number(n) ?? 1 }
        return ScrollRequest(direction: dir, amount: amount, times: times)
    }

    // MARK: - Websites

    static let knownSites: [String: String] = [
        "youtube": "https://www.youtube.com", "gmail": "https://mail.google.com", "google": "https://www.google.com",
        "google docs": "https://docs.google.com", "google drive": "https://drive.google.com", "drive": "https://drive.google.com",
        "google calendar": "https://calendar.google.com", "google maps": "https://maps.google.com", "maps on google": "https://maps.google.com",
        "twitter": "https://x.com", "x": "https://x.com", "x.com": "https://x.com", "reddit": "https://www.reddit.com",
        "github": "https://github.com", "netflix": "https://www.netflix.com", "amazon": "https://www.amazon.com",
        "facebook": "https://www.facebook.com", "instagram": "https://www.instagram.com", "linkedin": "https://www.linkedin.com",
        "chatgpt": "https://chatgpt.com", "chat gpt": "https://chatgpt.com", "wikipedia": "https://www.wikipedia.org",
        "hacker news": "https://news.ycombinator.com", "tiktok": "https://www.tiktok.com", "twitch": "https://www.twitch.tv",
        "outlook": "https://outlook.live.com", "spotify web": "https://open.spotify.com",
        "whatsapp web": "https://web.whatsapp.com", "notion": "https://www.notion.so", "figma": "https://www.figma.com",
        "yahoo": "https://www.yahoo.com", "bing": "https://www.bing.com", "espn": "https://www.espn.com", "cnn": "https://www.cnn.com",
        "bbc": "https://www.bbc.com", "ebay": "https://www.ebay.com", "pinterest": "https://www.pinterest.com",
        "discord": "https://discord.com/app", "slack": "https://app.slack.com", "whatsapp": "https://web.whatsapp.com",
        "spotify": "https://open.spotify.com", "telegram": "https://web.telegram.org", "messenger": "https://www.messenger.com",
    ]

    /// Names that are both a desktop app and a website: the runner opens the app if installed, else the site.
    static let appsWithSites: Set<String> = ["discord", "slack", "whatsapp", "spotify", "telegram", "messenger", "notion",
                                             "figma", "chatgpt", "chat gpt", "outlook"]

    public static func siteURL(_ target: String) -> String? {
        var t = target.trimmingCharacters(in: .whitespaces)
        for p in ["the website ", "website ", "the site ", "site "] where t.hasPrefix(p) { t = String(t.dropFirst(p.count)) }
        if let s = knownSites[t] { return s }
        // "youtube.com", "apple.com/mac", "news dot ycombinator dot com"
        t = t.replacingOccurrences(of: " dot ", with: ".")
        if t.hasPrefix("http://") || t.hasPrefix("https://") { return t }
        if !t.contains(" "), t.contains("."), let tld = t.split(separator: ".").last, tld.count >= 2, tld.count <= 10,
           tld.allSatisfy({ $0.isLetter }) || t.contains("/") {
            return "https://" + t
        }
        return nil
    }

    static let browsers: Set<String> = ["chrome", "google chrome", "safari", "arc", "firefox", "brave", "brave browser", "edge", "microsoft edge", "opera", "vivaldi", "browser", "my browser", "the browser"]

    /// "google honda civic", "search the web for…": the person said where.
    public static func namesTheWeb(_ t: String) -> Bool { matches(t.lowercased(), #"\b(google|the web|online|the internet)\b"#) }

    private static func host(_ url: String) -> String {
        (URL(string: url.contains("://") ? url : "https://" + url)?.host() ?? "").lowercased().replacingOccurrences(of: "www.", with: "")
    }
    private static func isGoogle(_ url: String) -> Bool { host(url).hasPrefix("google.") }

    /// The address that searches the site at `url`, for the sites Cloudy knows how to search.
    public static func searchURL(onSite url: String, _ q: String) -> String? {
        let h = host(url)
        let known = [("youtube", "youtube.com"), ("amazon", "amazon.com"), ("reddit", "reddit.com"), ("github", "github.com"), ("wikipedia", "wikipedia.org")]
        guard let s = known.first(where: { h == $0.1 || h.hasSuffix("." + $0.1) })?.0 else { return nil }
        return siteSearch(s, q)
    }

    /// "Searched YouTube" for an address made by `siteSearch`, so nobody has to read a long link.
    public static func searchedSite(_ url: String) -> String? {
        for (start, name) in [("https://www.youtube.com/results?", "YouTube"), ("https://www.amazon.com/s?", "Amazon"), ("https://www.reddit.com/search/", "Reddit"),
                              ("https://github.com/search?", "GitHub"), ("https://en.wikipedia.org/w/index.php?search", "Wikipedia")] where url.hasPrefix(start) { return "Searched " + name }
        return nil
    }

    static func siteSearch(_ site: String, _ q: String) -> String {
        let e = q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&+=#"))) ?? q
        switch site {
        case "youtube": return "https://www.youtube.com/results?search_query=\(e)"
        case "amazon": return "https://www.amazon.com/s?k=\(e)"
        case "reddit": return "https://www.reddit.com/search/?q=\(e)"
        case "github": return "https://github.com/search?q=\(e)"
        case "wikipedia": return "https://en.wikipedia.org/w/index.php?search=\(e)"
        default: return "https://www.google.com/search?q=\(e)"
        }
    }

    // MARK: - Keys

    static func normaliseKeys(_ k: String) -> String? {
        let words = k.replacingOccurrences(of: "+", with: " ").replacingOccurrences(of: "-", with: " ")
            .split(separator: " ").map(String.init).filter { $0 != "and" && $0 != "plus" }
        let map: [String: String] = [
            "command": "cmd", "cmd": "cmd", "control": "ctrl", "ctrl": "ctrl", "option": "opt", "alt": "opt", "opt": "opt",
            "shift": "shift", "enter": "return", "return": "return", "escape": "esc", "esc": "esc", "tab": "tab",
            "space": "space", "spacebar": "space", "delete": "delete", "backspace": "delete", "up": "up", "down": "down",
            "left": "left", "right": "right", "home": "home", "end": "end", "page": "", "pageup": "pageup", "pagedown": "pagedown",
        ]
        var out: [String] = []
        var i = 0
        while i < words.count {
            let w = words[i]
            if w == "page", i + 1 < words.count, ["up", "down"].contains(words[i + 1]) { out.append("page" + words[i + 1]); i += 2; continue }
            if let m = map[w] { if !m.isEmpty { out.append(m) } }
            else if w.count == 1 { out.append(w) }
            else if w.hasPrefix("f"), let n = Int(w.dropFirst()), n >= 1, n <= 20 { out.append(w) }
            else { return nil }
            i += 1
        }
        return out.isEmpty ? nil : out.joined(separator: "+")
    }

    // MARK: - Helpers

    static func originalTail(_ original: String, afterWord word: String) -> String? {
        guard let r = original.range(of: word + " ", options: [.caseInsensitive]) else { return nil }
        var tail = String(original[r.upperBound...]).trimmingCharacters(in: .whitespaces)
        if tail.lowercased().hasPrefix("out ") { tail = String(tail.dropFirst(4)) }
        while tail.hasSuffix(".") && !tail.hasSuffix("..") { tail.removeLast() }
        return tail.isEmpty ? nil : tail
    }

    /// Exactly the matched words, in the user's casing.
    static func originalSpan(_ original: String, _ lowered: String) -> String? {
        guard let r = original.range(of: lowered, options: [.caseInsensitive, .backwards]) else { return lowered }
        return String(original[r])
    }

    /// The user's own casing for a phrase we matched in lowercase.
    static func originalSuffix(_ original: String, _ lowered: String) -> String? {
        guard let r = original.range(of: lowered, options: [.caseInsensitive, .backwards]) else { return lowered }
        var tail = String(original[r.lowerBound...]).trimmingCharacters(in: .whitespaces)
        while tail.hasSuffix(".") && !tail.hasSuffix("..") { tail.removeLast() }
        return tail.isEmpty ? nil : tail
    }

    static func number(_ s: String) -> Int? {
        if let n = Int(s) { return n }
        // Includes what speech recognition often hears instead ("tab for" = tab 4).
        return ["one": 1, "won": 1, "two": 2, "to": 2, "too": 2, "three": 3, "tree": 3, "four": 4, "for": 4, "fore": 4,
                "five": 5, "six": 6, "seven": 7, "eight": 8, "ate": 8, "nine": 9, "ten": 10][s]
    }

    static func matches(_ s: String, _ pattern: String) -> Bool {
        s.range(of: pattern, options: .regularExpression) != nil
    }

    static func capture(_ s: String, _ pattern: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)), m.numberOfRanges > 1,
              let r = Range(m.range(at: 1), in: s) else { return nil }
        let v = String(s[r]).trimmingCharacters(in: .whitespaces)
        return v.isEmpty ? nil : v
    }
}
