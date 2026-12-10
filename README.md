# Herdz

A chat-first phone app for Herdr. It shows agents as conversations, never as terminals.

- `mockup/`: the screen mockups, one `.dc.html` per screen. `Glass*` files are the current
  direction (Liquid Glass); the rest are the first flat pass. `canvas.json` records their layout.
  This folder is the source of truth.
- `research/`: how the app talks to Herdr.

## Decisions so far

- **Chats first, terminal second.** Agent panes show as chats. A raw Terminal screen with a key bar
  is there as an escape hatch (from a chat's ⋯ menu or a Spaces card).
- **Chat comes from the agent's own session file.** It is never parsed from terminal text. See `research/feasibility.md`.
- **Compose** takes photos, camera shots, pasted screenshots and dictation
  (on-device model or Apple speech).
- **Spaces** mirror the desktop: tabs drawn as maps of their pane splits.
- **Status line** strip under each chat: model, ctx, 5h / 7d limits, branch, PR.
  Style option: the app's own look (default) or the user's statusLine command output.
- **Files and Changes** per space: browse and read files (markdown rendered),
  and the worktree's git changes with diffs, plus discard, commit and open PR. "Ask Claude" hands
  a file or diff to the agent.
- **Look:** Liquid Glass on the control layer only (Apple HIG), compact density,
  user-picked background (Aurora, Ocean, Ember, Plain).
- **Settings** match what the official Herdr phone app offers (machines from SSH config and Tailscale,
  banners, dictation, swipe actions), plus alerts when the app is closed, status line and background.
- **Agents:** Claude Code only in v1; the transcript reader is a protocol so Codex can follow.
- **Codebase:** native Swift / SwiftUI, iPhone only. Non-UI code lives in a `HerdzCore` package so Android stays possible.
- **Changes** gets write actions in v1: discard, commit, open PR.
- **No alerts when the app is closed** in v1; banners while it is open.
- **Nothing installed on the Mac.** Terminals are linked to Claude sessions through `~/.claude*/sessions/<pid>.json`. An optional status line hook adds limits and cost.

Spec: `docs/specs/2026-12-07-herdz-v1-design.md`.

## Open questions

- None open in this file. Current state and what's next: `HANDOFF.md`.
