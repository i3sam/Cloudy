import Foundation

/// What a regular user of an app just knows: where things live and the fast way there.
/// Only the guide for the app or site in front is given to the AI. It's advice; the screen always wins.
public enum AppGuide {
    struct Guide { let apps: [String]; let hosts: [String]; let text: String }

    static let guides: [Guide] = [
        Guide(apps: ["iphone mirroring"], hosts: [], text: """
        This is the user's real iPhone, shown in a window. The screenshot is only the iPhone's screen. A click is a tap. Nothing on it has a real name: the list is text read off the picture, so for icons aim with x,y. \
        Open an app: iphone with do=open_app (never open_app: that opens it on the Mac). Leave an app: iphone do=home. Go back a page: tap the arrow or name at the top left. Search inside an app: many have it at the bottom, or scroll up a little to reveal it. \
        Lists: scroll with x,y over the list. Next page or photo: scroll right. Swipe a row or pull down: drag. Long press: click with hold=true. Typing goes to the field you tapped, so tap it first. Autocorrect can change words: check the text before sending. \
        In a chat the send button is a round arrow beside the box; Cloudy asks the user first. Never tap a phone or video icon, pay, or enter a passcode unless the user asked for exactly that; if unsure use ask_user. The iPhone's camera and microphone don't work here. \
        If it says iPhone in Use, asks for a password or can't connect, use ask_user: only the user can fix that.
        """),
        Guide(apps: ["illustrator"], hosts: [], text: """
        Illustrator: a canvas app. Home screen: “New file”/“Create new”; or menu File > New, then the dialog's Create button. Tools by single key (canvas focused, not typing): v select, a direct select, p pen, b brush, n pencil, m rectangle, l ellipse, \\ line, t type, i eyedropper, r rotate, s scale, shift+x swap fill/stroke, d default colours. \
        A shape stays selected after you draw it, and choosing a colour recolours whatever is selected: press cmd+shift+a (deselect) before choosing the next colour, then draw. Draw shapes with drag (modifiers shift = perfect circle/square, opt = from the centre). Clicking once on the canvas with a shape tool opens a dialog for an exact size. After typing text press esc, then v. cmd+0 fits the artboard, cmd+2 locks, cmd+g groups, cmd+d repeats. Colours: Properties panel on the right, or double-click the fill square at the bottom of the toolbar and type a hex code.
        """),
        Guide(apps: ["photoshop"], hosts: [], text: """
        Photoshop: a canvas app. Tools by single key: v move, m marquee, l lasso, w quick select, c crop, i eyedropper, b brush, e eraser, g gradient/fill, t type, u shapes. cmd+t transform (return applies), cmd+j duplicate layer, cmd+d deselect, x swaps colours. Layers panel is at the bottom right.
        """),
        Guide(apps: ["indesign"], hosts: [], text: "InDesign: a canvas app. v select, a direct select, t type (drag a text frame first), f frame, m rectangle, l ellipse, \\ line. cmd+d places a file, w previews."),
        Guide(apps: ["figma"], hosts: ["figma.com"], text: "Figma: a canvas app. v move, f frame, r rectangle, o ellipse, l line, t text, p pen. Draw with drag. cmd+/ or cmd+k searches every action. shift+1 fits everything. Layers on the left, design properties on the right."),
        Guide(apps: ["blender"], hosts: [], text: "Blender: keys act on the area under the pointer, so hover the viewport first. g move, r rotate, s scale, shift+a add, x delete, tab edit mode."),
        Guide(apps: ["discord"], hosts: ["discord.com"], text: """
        Discord: servers are the far-left icon column, channels the next column, messages in the middle, message box at the bottom. Fastest way to any server, channel or person: cmd+k, type the name, return (this return only opens it). \
        opt+up/down changes channel, cmd+shift+m mutes the mic, cmd+shift+d deafens, esc marks a channel read. To reply to a message: hover it and use its Reply arrow. Return in the message box sends.
        """),
        Guide(apps: ["instagram"], hosts: ["instagram.com"], text: """
        Instagram: menu on the left (Home, Search, Explore, Reels, Messages, Notifications, Create, Profile). Direct addresses: instagram.com/direct/inbox/ messages, /explore/, /reels/, /<username>/ a profile. Notifications and Search open as a side panel, so click them. \
        Double-clicking a post likes it; the heart, comment bubble and paper plane are under the post. Next/previous post or story: right/left keys.
        """),
        Guide(apps: ["reddit"], hosts: ["reddit.com"], text: """
        Reddit: direct addresses: reddit.com/notifications, /r/<name>/, /r/<name>/top/, /user/me/, /search/?q=<words>, /submit new post. Search is the top bar; notifications (bell), chat and create are top right. Under a post: upvote, downvote, comments, share. The comment box says “Join the conversation”; its Comment button posts.
        """),
        Guide(apps: ["whatsapp"], hosts: ["web.whatsapp.com"], text: "WhatsApp: chats on the left, open chat on the right, message box at the bottom. Open a chat: cmd+f, type the name, then click the result. Return in the message box sends."),
        Guide(apps: [], hosts: ["youtube.com"], text: "YouTube: direct addresses: /results?search_query=<words>, /feed/subscriptions, /feed/history, /playlist?list=WL watch later. Player keys (not in a text box): k play/pause, j/l 10 s back/forward, m mute, f full screen, c captions, shift+n next. Skip an ad with its Skip button."),
        Guide(apps: ["twitter"], hosts: ["x.com", "twitter.com"], text: "X: /home, /explore, /notifications, /messages, /compose/post, /search?q=<words>. Menu on the left. Keys: j/k next/previous post, l like, r reply, n new post, / search."),
        Guide(apps: [], hosts: ["tiktok.com"], text: "TikTok: /search?q=<words>, /following, /messages. Up/down keys change video, l likes, m mutes, space pauses."),
        Guide(apps: [], hosts: ["facebook.com"], text: "Facebook: /notifications, /messages, /marketplace, /groups. Search is top left; notifications, messages and account are top right."),
        Guide(apps: [], hosts: ["linkedin.com"], text: "LinkedIn: /feed, /mynetwork, /jobs, /messaging, /notifications. Icons across the top."),
        Guide(apps: ["slack"], hosts: ["app.slack.com"], text: "Slack: cmd+k jumps to any channel or person. cmd+shift+a all unreads. Return in the message box sends."),
        Guide(apps: ["spotify"], hosts: ["open.spotify.com"], text: "Spotify: cmd+k or cmd+l searches. space play/pause, cmd+right next, cmd+left previous. The big green button plays an album or playlist; double-click plays a song row."),
        Guide(apps: [], hosts: ["mail.google.com"], text: "Gmail: c compose (needs shortcuts on), / search, or use the Compose button top left. To, Subject and body are separate fields. cmd+return sends."),
        Guide(apps: ["notion"], hosts: ["notion.so"], text: "Notion: cmd+k or cmd+p finds a page, cmd+n new page, / inserts a block."),
    ]

    public static func text(app: String, url: String?) -> String? {
        // In a browser the site decides, not the browser's name.
        if let url, let host = URL(string: url)?.host?.lowercased() {
            return guides.first { $0.hosts.contains { host == $0 || host.hasSuffix("." + $0) } }?.text
        }
        let a = app.lowercased()
        return guides.first { $0.apps.contains { a.contains($0) } }?.text
    }
}
