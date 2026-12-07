# Feasibility (checked 2026-12-07, hc 0.1.23, herdr-app 0.1.20)

## Talking to Herdr

herdr-core has a public JSON-RPC 2.0 API meant for app builders (Apache-2.0).
`hc schema` prints it as OpenRPC; a copy is in `hc-api-schema.json`.

Transport: SSH to the Mac, run `hc connect` and speak JSON lines over stdin/stdout.
Mobile access over Tailscale + Remote Login already works for the official app.

| Need | Method |
|---|---|
| Agent status feed (working / blocked / idle / done) | `events.subscribe` |
| Spaces, tabs, pane splits | `doc.get {name: "herdr-app"}` → `spaces[].tabs[].root` split tree |
| Read a screen (shell pane last line) | `terminal.read` |
| Send a reply / press keys / stop | `terminal.send`, `terminal.keys`, `terminal.interrupt` |
| Attach a photo | `terminal.put` (file lands beside the terminal) |
| Files: read | `file.read` (8 MB cap, line ranges) |
| Files: list, git status, diffs | `machine.exec` (`git ls-files`, `git status --porcelain=v2`, `git diff`) |
| Start an agent in a tab | `terminal.run` with `herdr.space` / `herdr.tab` labels |

## Chat without a terminal

Claude Code writes each session to `~/.claude*/projects/<cwd-slug>/<session>.jsonl`
(user / assistant text, `tool_use`, `tool_result`, `thinking`). The app renders that.

Linking a Herdr terminal to its session file: a Claude Code SessionStart hook runs
`hc label $HC_TERMINAL_ID claude.transcript=<transcript_path>`.

Permission prompts: the agent's `blocked` status plus the pending `tool_use` in the
transcript; buttons press the matching keys. A PermissionRequest hook would give the
question as structured data.

Codex keeps sessions in `~/.codex/sessions` in another format: needs its own reader.

## Status line

Claude Code pipes JSON (model, context window, rate limits, cost) to the statusLine
command. A wrapper can save that JSON per session (file or terminal label); the app
draws it natively, or runs the user's own command for "My status line".

## Hard parts

- Alerts when the app is closed: iOS can't hold SSH in the background → a helper on the Mac
  subscribes to events and pushes (APNs or ntfy).
- Distribution: paid Apple Developer account for TestFlight (free signing lasts 7 days).

## Existing clients

Official: herdr.dev/mobile (terminal-first, banners only while open, dictation, photos,
pane maps, search). Open source: Heeler, herdrup, herdrm. Others: Herdwick.
