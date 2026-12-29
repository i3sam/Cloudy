<p align="center"><img src="docs/icon.png" width="128" alt="Cloudy"></p>

<h1 align="center">Cloudy</h1>

<p align="center">Control your Mac with your voice. Free and open source.</p>

Say what you want and Cloudy clicks, types, scrolls and draws for you, in almost any app. It is an open-source alternative to OpenAI Skydive.

This is an early version, so expect rough edges. It understands English only for now.

<p align="center"><a href="https://github.com/i3sam/Cloudy/raw/main/site/download/Cloudy.dmg"><b>Download for Mac</b></a><br>Free. macOS 26 or later, on Apple silicon.</p>

<p align="center"><img src="docs/draw.gif" width="880" alt="Cloudy drawing a smiling cloud on a whiteboard after being asked to"></p>

<p align="center">⭐ <b>If you like Cloudy, give it a star.</b> It helps other people find it.</p>

## See it work

**Everyday commands run instantly, without an AI**

<img src="docs/tabs.gif" width="880" alt="Cloudy switching browser tabs and scrolling">

**It finds things for you**

<img src="docs/ask.gif" width="880" alt="Cloudy opening the Records section of a page, then searching for the highest skydive">

**It writes and edits, in any app**

<img src="docs/write.gif" width="880" alt="Cloudy writing a thank you note in TextEdit, then making it bigger with a bold first line">

These are recordings of the real app at normal speed. The commands were fed in as text for the recording, and the captions were added afterwards.

## What it does

- **Hands-free.** Say "Hey Cloudy" and keep talking. No keys to hold.
- **Instant everyday commands.** Tabs, scrolling, apps, volume and typing run on your Mac without waiting for an AI.
- **Whole tasks in one sentence.** "Find USB-C cables on Amazon and open the cheapest one." It works out the steps itself.
- **Knows what's open.** It sees your apps, tabs and what's playing, and goes to what you already have.
- **Works by sight.** For bigger tasks it looks at the screen, so it isn't tied to one browser or app.
- **Asks first.** It checks with you before sending a message or quitting an app. Answer by voice or with a click.
- **Its own pointer.** Where an app allows it, Cloudy clicks without moving your cursor.
- **Remembers.** Tell it something once and it keeps it in a file on your Mac.

<p align="center"><img src="docs/asks-first.png" width="560" alt="Cloudy asking “Send this email to Dana?” with Cancel and Allow"></p>

## Try saying

- "Hey Cloudy, open YouTube"
- "Go to tab three"
- "Scroll down slowly"
- "Set the volume to 40"
- "Play the first video"

## Pick your AI

| Option | What you need |
| --- | --- |
| ChatGPT | Sign in with your ChatGPT account. A free one works too |
| OpenAI, Anthropic, Gemini, OpenRouter | Your own API key, kept in the macOS Keychain |
| Ollama | Nothing leaves your Mac. Cloudy looks at your Mac and suggests the free models that suit it, leaving memory for your other apps. Small ones are best at simple requests; a Mac with more memory can run stronger ones, not yet tested by us |

<p align="center">
<img src="docs/choose-ai.png" width="49%" alt="Setup: sign in with ChatGPT, use an API key, or run on this Mac">
<img src="docs/settings.png" width="49%" alt="Settings: choosing the AI and the model">
</p>

## Requirements

- A Mac with Apple silicon
- macOS 26 or later
- To build it: Xcode with Swift 6.2 or later

## Install it

1. [Download Cloudy](https://github.com/i3sam/Cloudy/raw/main/site/download/Cloudy.dmg), open it and drag the app to Applications.
2. Open Cloudy. If macOS won't open it, see [the note below](#if-macos-wont-open-the-installed-app).
3. Follow the four setup steps, then start talking.

## Build it

```sh
git clone https://github.com/i3sam/Cloudy.git
cd Cloudy
./scripts/build-app.sh
open build/Cloudy.app
```

To make the installer as well:

```sh
pip install dmgbuild
./scripts/make-dmg.sh
```

Run the tests with `swift test`.

### If macOS won't open the installed app

Cloudy isn't signed with a paid Apple developer account. Open **System Settings → Privacy & Security**, scroll down and choose **Open Anyway**.

## Permissions

| Permission | Why |
| --- | --- |
| Microphone and Speech Recognition | To hear you. Speech is recognised on your Mac. |
| Accessibility | To click, type and scroll. |
| Screen Recording | To see the app you're asking about. |

<p align="center"><img src="docs/permissions.png" width="560" alt="Setup: the four permissions, each with an Allow button"></p>

## Privacy

Speech is turned into text on your Mac. When a task needs an AI, your request and a picture of the screen go to the AI you chose. With Ollama, they stay on your Mac. The full details are in the [privacy page](site/privacy.html).

Signing in with ChatGPT uses OpenAI's open-source Codex engine, which Cloudy downloads the first time and checks before using.

## Code

- `Sources/Cloudy`: the app, including voice, screen, pointer, AI and windows
- `Sources/CloudyCore`: understanding commands and memory, with no interface code
- `Tests`: tests for `CloudyCore`
- `site`: the website, plain HTML, CSS and JavaScript with no build step

## Licence

[MIT](LICENSE) © 2026 Mohammed Essam. The Outfit font is under the [SIL Open Font License](Resources/Fonts/OFL.txt). The website’s sounds are public-domain (CC0) recordings from [VS Chamber Orchestra: Community Edition](https://github.com/sgossner/VSCO-2-CE), [Kenney](https://kenney.nl) and [rubberduck on OpenGameArt](https://opengameart.org/content/100-cc0-sfx).

Cloudy is an independent project and isn't affiliated with OpenAI.
