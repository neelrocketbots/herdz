<p align="center">
  <img src="docs/icon.png" width="128" alt="Herdz app icon">
</p>

<h1 align="center">Herdz</h1>

<p align="center"><strong>Your Claude Code agents, on your iPhone.</strong></p>

Herdz is a native iPhone app for [Herdr](https://herdr.dev). It shows the Claude Code agents running on your Mac as conversations rather than terminals. You can see which ones need you, approve their prompts, reply, and keep an eye on everything else, over plain SSH.

<p align="center">
  <img src="docs/screenshots/inbox.png" width="240" alt="Inbox: agents grouped by Needs you, Working, Done and Idle">
  <img src="docs/screenshots/chat.png" width="240" alt="A chat with tool calls, markdown and code">
  <img src="docs/screenshots/approve.png" width="240" alt="The approve sheet for a Bash command">
</p>

## What it does

- **Inbox.** Every agent, sorted by what needs you: Needs you, Working, Done and Idle. A prompt waiting for you sits at the top with a Review button.
- **Chats, not terminal text.** Each agent's conversation comes from its own Claude Code session file: messages, tool calls with their results, markdown, code, images and links.
- **Approve from the phone.** Permission prompts, questions, multi-select answers and plans each get a native card. Every key press is checked against the live screen before it goes.
- **Reply and steer.** Send messages, queue them while Claude works, attach photos or dictate. A key row gives you esc, ctrl, ⇧tab and the arrows when you need them.
- **Subagents and background work.** The Activity sheet lists running subagents (with their own chats) and background commands (with their output).
- **Spaces.** Herdr's spaces, tabs and panes, each pane with a live preview, plus a raw Terminal screen when you need it.
- **Light on battery and data.** Polling backs off when nothing changes and slows in Low Power Mode or on cellular, and big transcript reads are compressed.

<p align="center">
  <img src="docs/screenshots/plan.png" width="190" alt="A plan to approve">
  <img src="docs/screenshots/activity.png" width="190" alt="Activity: subagents and background commands">
  <img src="docs/screenshots/space.png" width="190" alt="A space with live pane previews">
  <img src="docs/screenshots/terminal.png" width="190" alt="The Terminal screen with the key row">
</p>

## How it works

Herdz connects to your Mac over SSH (Remote Login, for example across your Tailscale tailnet) and runs `hc connect`, herdr-core's JSON-RPC interface. Through that one connection it follows Herdr's terminals, reads Claude Code's session files, reads the screen to answer prompts, and sends keys. Nothing is installed on the Mac, and no server sits in between: the traffic goes only from your phone to your Mac.

The non-UI code (connection, transcript parsing, prompts, subagents) lives in the `HerdzCore` Swift package, so it is tested on its own and could back another client.

## Requirements

- An iPhone on iOS 26 or later.
- A Mac running the Herdr desktop app with herdr-core (`hc`) and Claude Code.
- SSH access from the phone to the Mac.

## Building

You need Xcode 26 and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
cd App
echo 'DEVELOPMENT_TEAM = ABCDE12345' > Config/Local.xcconfig   # your Apple team ID (gitignored)
xcodegen generate
open Herdz.xcodeproj
```

Tests:

```sh
cd HerdzCore && swift test                         # the core package
xcodebuild test -project App/Herdz.xcodeproj -scheme Herdz \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro'   # the app
```

The app has preview modes with sample data for working on screens without a Mac, for example `-herdzPreviewInbox` or `-herdzPreview -herdzPreviewChat` as launch arguments. `scripts/preview-shot.sh` builds one and saves a screenshot. Releases to TestFlight are described in [docs/release.md](docs/release.md).

## Repository

- `App/`: the SwiftUI app (`project.yml` is the source; the Xcode project is generated).
- `HerdzCore/`: the UI-free Swift package and its tests.
- `docs/specs/`: the v1 design.
- `research/`: how the app talks to Herdr, and the hc API schema.
- `mockup/`: the original screen mockups.
- `site/`: the website.

## Status

In development, not yet on the App Store or TestFlight. Herdz is an independent project and isn't affiliated with Herdr.

## License

[Apache License 2.0](LICENSE).
