# Herdie v1 design

Date: 2026-12-07. Targets hc 0.1.23, herdr-app 0.1.20, Claude Code 2.1.x.
API reference: `research/hc-api-schema.json`. Visual reference: `mockup/Glass*.dc.html`.

## Goal

A chat-first iPhone app for Herdr. From the phone you can follow every agent, approve its prompts, reply with text or photos, and ship its changes, without a terminal view.

- First user: the author, installed from Xcode or TestFlight.
- Built so an App Store release to other Herdr users needs no rewrite.
- Success: away from the desk, no agent waits on you unnoticed while the app is open, and every routine reply or approval takes a few taps.

## Scope

In v1:

- iPhone only, iOS 26, native Swift and SwiftUI with Liquid Glass. Default background is pitch black.
- Claude Code agents only.
- Onboarding, Agents inbox, Chat, Approve, Compose, status line strip, Spaces, shell pane cards, Files (read-only), Changes (read, discard, commit, open PR), Settings.
- In-app banners while the app is open.
- Siri (and so CarPlay voice): ask what is waiting, approve / deny, dictate a reply.

Not in v1:

- Alerts when the app is closed (needs an Apple push key and a Mac helper; revisit later).
- Codex (the transcript reader is a protocol so it can be added).
- Android (the core package is kept UI-free so it can be ported to Rust or Skip).
- Creating, renaming or closing spaces and tabs.
- Port-forward preview of dev servers.
- CarPlay screens (needs an Apple category entitlement Herdie does not fit) and spoken announcements of new prompts (need closed-app pushes).
- A terminal view, ever.

## Architecture

One Xcode project with two parts. Nothing is installed on the Mac.

### `HerdieCore` (Swift package, no UI imports)

| Unit | Does | Depends on |
|---|---|---|
| `SSHTransport` | Protocol: open a session, run a command, give a byte stream. Implemented with Citadel. | Keychain / Secure Enclave |
| `HCClient` | JSON-RPC 2.0 over the `hc connect` stream: request ids, replies, event stream, heartbeat watchdog, reconnect. | `SSHTransport` |
| `HerdrStore` | Live model of terminals, agent status, spaces / tabs / pane splits. Updated from events; replaced on `missed`. `@Observable`. | `HCClient` |
| `SessionLocator` | Terminal → foreground pid → `~/.claude*/sessions/<pid>.json` → session file path. | `HCClient` |
| `TranscriptReader` | Incremental `file.read` from a saved line offset, parsing Claude Code JSONL into chat items. Behind `TranscriptSource`. | `HCClient` |
| `Actions` | Reply, approve / deny, stop, photo upload, shell pane restart / stop, git read and write. | `HCClient`, `HerdrStore` |

### `Herdie` (SwiftUI app)

Screens follow the Glass mockups: Onboarding, Agents, Chat, Approve, Compose, Spaces, Space, Files, Changes, Settings. Views read `HerdrStore` models and call `Actions`. They never touch SSH or `HCClient` directly.

### Data flow

Events → `HerdrStore` → views. User action → `Actions` → `hc` → resulting events update the store. Nothing is updated optimistically except an outgoing message's "sending" state, cleared when the user record appears in the transcript.

## Connection

### Onboarding

Welcome → Find your Mac → Let Herdie in → Checking → Agents.

- **Welcome** lists the prerequisites: Herdr running, Remote Login on, Tailscale on both devices.
- **Find your Mac**: Macs advertising SSH on the local network (Bonjour `_ssh._tcp`), or a typed address (Tailscale MagicDNS name or IP) and Mac username.
- **Let Herdie in**:
  - Default key: P-256 in the Secure Enclave, never exportable, usable after first unlock (so Siri can connect while the phone is locked).
  - Or import an existing ed25519 / RSA key from Files or the clipboard, stored in the Keychain with this-device-only access.
  - Add the public key either with the Mac password once (Herdie logs in and appends to `~/.ssh/authorized_keys` if missing; the password is never stored) or by copying / AirDropping a one-line command to run on the Mac.
- **Checking** runs each step for real and maps failures to a fix (see Errors). Offers the optional status line hook.

### Host trust

The host key fingerprint is shown and pinned on first connect. A changed key is a hard stop showing both fingerprints; Herdie connects again only after the user accepts the new key.

### Starting `hc`

Exec channel: `$SHELL -lc 'exec hc connect'`, falling back to `~/.local/bin/hc connect`, so a non-login PATH does not hide `hc`. Then:

1. `hello` — check the hc version is at least 0.1.23.
2. `events.subscribe {docs: ["herdr-app"]}` — terminal snapshot, then changes; heartbeat every 15 s.
3. `doc.get {name: "herdr-app"}` — spaces, tabs, pane split trees.

### Lifecycle

- Connected while the app is in the foreground. Backgrounding closes the connection after about 5 s.
- Returning reconnects, resubscribes, and resumes each open transcript from its saved line offset. Cached content shows meanwhile.
- No heartbeat for 40 s → reconnect with backoff 1, 2, 5, 10, 30 s, with a thin "Reconnecting…" bar.
- Several Macs can be saved; one is connected at a time, switched in Settings. Herdr's own machine support (`on`) shows a Mac's remote machines.

### Errors

| Failure | Message |
|---|---|
| Host unreachable | Can't reach Mac. Is Tailscale on? |
| Auth refused | Key not accepted. (Button: set up key again) |
| Port 22 closed | Remote Login is off. |
| `hc` not found | Herdr not found on Mac. |
| `hc` too old | Update Herdr. |
| Host key changed | Hard stop with both fingerprints. |

Anything else shows the raw error under "Details".

### Privacy

All traffic stays between the phone and the Mac over SSH. No server, analytics or crash reporting in v1.

## Agents

### Detection

A terminal is a Claude agent if Herdr reports `agent: "claude-code"` or its foreground argv[0] is `claude`. Everything else is a shell pane, shown only under Spaces.

### Session lookup (no hook)

1. `terminal.get` → `foreground.pid`.
2. `file.read ~/.claude*/sessions/<pid>.json` (every `~/.claude*` folder; first match wins) → `sessionId`, `cwd`.
3. Session file: `~/.claude*/projects/<cwd-slug>/<sessionId>.jsonl` in the same folder.
4. Redo the lookup when the foreground pid changes and before each transcript read where `sessions/<pid>.json` changed (`updatedAt`).

If spike 2 shows the session id is not updated on `/clear` or resume: fall back to the newest `.jsonl` in that project folder modified since the process started.

### Agents inbox

- Groups: **Needs you** (blocked), **Working**, **Done** (finished since last viewed), **Idle**.
- Row: space / tab name from the Herdr doc, last assistant line from the session file, age.
- Read state: last-seen turn per terminal, stored on the phone.
- Banners while open when an agent becomes blocked or finishes.

## Chat

- First open: last 400 lines; earlier pages load on scroll-up.
- Then only new lines, read on that terminal's `status` / `turn` events and every 1.5 s while it is working and on screen.
- Rendered:
  - user text and assistant text (markdown)
  - thinking (collapsed)
  - each `tool_use` with its `tool_result` as one collapsible row; edit tools show a diff
  - unknown record types are skipped, never fatal
- Transcripts are cached on the phone, keyed by session id.
- A new session id in the same terminal shows a "New session" divider.

## Approve

- Trigger: agent status `blocked`.
- Request: the last `tool_use` with no matching `tool_result`. The sheet shows tool, target (file or command) and a diff preview.
- Buttons send `terminal.keys`: Yes `["1"]`, Yes and don't ask again `["2"]`, No `["esc"]`. Exact keys confirmed by spike 1.
- Before sending, re-check that the agent is still blocked on the same `tool_use` id; otherwise refresh the sheet.
- If no request can be matched: "Couldn't read this prompt", with only Deny (`esc`) and Open chat.

## Compose

- Send: `terminal.send`. While the agent is blocked the composer is disabled with "Waiting for approval" (`hc` refuses to type into a blocked program).
- Photos and camera: compressed to JPEG, at most 2 MB, uploaded with `terminal.put`; the returned path is added to the message.
- Paste and on-device dictation (Apple speech recognizer).
- Stop: `terminal.interrupt`.

## Status line strip

Without any hook:

- Model and context use from the latest assistant record's `model` and `usage` (input + cache tokens) in the session file, against a per-model context size table in `HerdieCore`.
- Branch and PR via `machine.exec` (`git branch --show-current`, `gh pr view --json number,state,url`), refreshed on each turn.

Optional status line hook, offered in Checking and Settings:

- Wraps the user's `statusLine` command. It labels the terminal `claude.status=<compact JSON>` (model, context, rate limits, cost) only when the value changes, and `claude.statusline=<the user command's output>`.
- Adds 5h / 7d limits and cost to the strip, and enables the "My status line" style.
- Installed over the same connection after showing the change: writes the script, merges `statusLine` into the Claude settings file, keeps the user's original command.

## Spaces

- From the `herdr-app` doc, kept live by the subscription.
- Each space lists its tabs drawn as maps of their pane splits. Tapping an agent pane opens its chat; tapping a shell pane opens its card.
- **Shell pane card:** command, status, last non-empty line (`terminal.read`), refreshed on that terminal's turn / status events.
  - Stop: `terminal.interrupt`.
  - Restart: `terminal.kill`, then `terminal.run` with the same argv, cwd and labels, so it stays in its tab.
- **Files** and **Changes** buttons on each Space screen (as in `mockup/GlassSpace.dc.html`). The Changes button shows a count of changed files.
- The chat header links to its space, so Files and Changes are two taps from any chat.

### A space's worktree

Files and Changes work on one git worktree per space:

1. `git rev-parse --show-toplevel` in the cwd of the space's first agent pane, else its first pane.
2. If panes of one space sit in different worktrees, a picker at the top of Files / Changes switches between them.
3. No git repo: Files lists the folder with `ls` instead, and Changes is hidden.

## Files

- Tree from `git ls-files` in the space's worktree (`machine.exec`).
- Open with `file.read`: markdown rendered, code with syntax colouring, first 2,000 lines then more on scroll.
- Ask Claude: `terminal.send` to the agent in that worktree: "Look at `<path>`" plus the user's note. With several agents there, a picker chooses one; with none, the button is hidden.

## Changes

- List: `git status --porcelain=v2 -z`. Diffs: `git diff` and `git diff --cached` per file.
- Ask Claude: sends the path and hunk range.
- Write actions, all through `machine.exec` in the worktree, behind a confirm sheet listing the exact files:

| Action | Commands |
|---|---|
| Discard | tracked files: `git restore --staged --worktree -- <paths>`; untracked files: `git clean -f -- <paths>`; files listed in red, second tap required |
| Commit | `git add -- <paths>`, then `git commit -F -` with the message on stdin |
| Open PR | `git push -u origin HEAD`, then `gh pr create --title <t> --body-file -` |

- Disabled while any agent in that worktree is working; the sheet says why.
- git / gh output is shown as-is on failure (e.g. GPG signing needs input). Nothing retries a different way.

## Siri and CarPlay

App Intents, so Siri works on the phone and through CarPlay's voice interface. No CarPlay screens.

| Intent | Example phrase | Does |
|---|---|---|
| `WaitingAgentsIntent` | "What's waiting in Herdie?" | Speaks the blocked agents and their requests, then finished ones. |
| `ApproveIntent(agent)` | "Approve upglance in Herdie" | Reads the pending request aloud, asks for confirmation, presses Yes. |
| `DenyIntent(agent)` | "Deny upglance in Herdie" | Presses `esc` after confirmation. |
| `ReplyIntent(agent, text)` | "Tell upglance in Herdie to run the tests" | `terminal.send` after confirmation. |

- `AgentEntity`: agents by space / tab name, from the list cached on the phone at the last connection.
- Each intent connects on demand with `HerdieCore` (SSH → `hc connect` → one or two calls → close). No background connection.
- Approve uses the same checks as the Approve sheet (still blocked, same `tool_use` id). If anything changed, Siri says so and does nothing.
- Setting "Siri actions while locked", default on: reading is always allowed; approve, deny and reply always need the spoken confirmation.
- If the Mac cannot be reached in time, Siri says "Couldn't reach your Mac" and does nothing.

## Settings

As the official Herdr phone app (machines, banners, dictation, swipe actions), plus: status line style and hook, background (Black — the default, pure #000 — Aurora, Ocean, Ember, Plain), keys and host fingerprints per Mac.

## Testing

- `HerdieCore` unit tests with `swift test` on the Mac:
  - transcript parser against trimmed real session files as fixtures, including unknown record types
  - `SessionLocator` against sample `sessions/<pid>.json` files
  - `HCClient` against a fake transport replaying a recorded `hc connect` session
  - `HerdrStore` for every event type, including `missed`
- Mac-only integration target: runs a real local `hc connect` (no SSH) and checks hello → subscribe → list → session lookup against the running Herdr.
- SwiftUI previews with fixture data for every screen; a manual check on the iPhone over Tailscale at each milestone.

## Spikes (before the screens that need them)

1. Approve keys against Claude Code 2.1.337's permission prompt.
2. Whether `sessions/<pid>.json` gets the new session id after `/clear` and after a resume.
3. Citadel authenticating with a Secure Enclave P-256 key against macOS sshd.
4. An App Intent with the phone locked: Tailscale + SSH + `hc connect` + one call within Siri's time limit, in CarPlay.

## Build order

Each milestone runs on the phone.

1. `SSHTransport` + `HCClient`; onboarding with typed address and generated key (password or command).
2. Agents inbox from live events and session lookup.
3. Chat: read, reply, stop.
4. Approve.
5. Compose (photos, dictation) and status line strip.
6. Spaces and shell pane cards.
7. Files and Changes, including write actions.
8. Onboarding polish: Bonjour discovery, key import, remaining error screens, status line hook installer.
9. Siri intents (after spike 4).

## Risks

- Claude Code's prompt keys and JSONL records change between versions. Both are isolated in one file each, tested against captured samples.
- `sessions/<pid>.json` is not a documented interface. The fallback lookup covers its absence.
- Large transcripts: incremental reads and the on-phone cache keep opens fast; `file.read` caps at 8 MB per call.
