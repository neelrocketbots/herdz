# Plan 3c spikes: subagent prompts (Claude Code 2.1.337, Opus 5.5)

Throwaway terminal `herdie-3c-spike` (t5q) in a scratch repo. Transcripts were under `~/.claude/projects/-Users-neel-Dev-herdie--worktrees--bench-plan3c-spike/<session>/`. Note: `hc terminal ...` does not exist in this hc; the commands are top-level (`hc send`, `hc get`, `hc read`, `hc keys`).

## Key surprise

This Claude version's Agent tool has no foreground option and no `run_in_background` parameter. Every subagent launches async (`meta.json` has `"requestShape":"background"`). The model said so in both runs. So "foreground" and "background" are the same shape here: the Agent call returns "Async agent launched successfully" within ~0.2 s, the main turn ends, and the subagent's tool prompt then blocks the terminal. A true foreground (open main `Agent` call) was not reproducible on this version.

## Step 2: "foreground" prompt

| Item | Result |
|---|---|
| status when blocked | `state=blocked kind=permission msg="approve Bash: touch fg.txt"`, `status_ms` 1796656176000 (15:09:36.0Z) |
| main transcript | `Agent` tool_use at 15:09:33.8, its result ("Async agent launched") at 15:09:33.99, then a final assistant text and `turn_duration` at 15:09:36.6. No open `Agent` call; the last records are not a tool_use |
| subagent files | `agent-<id>.meta.json` written 15:09:34 with no `finished` key; `agent-<id>.jsonl` last record is an assistant `Bash` tool_use `touch fg.txt` (ts 15:09:35.8, file mtime 23:09:35 local) |
| file vs status_ms | jsonl mtime (35 s) is about 1 s before `status_ms` (36 s) |
| screen | Header `Bash command · from the general-purpose agent`, then command, then `Do you want to proceed? 1. Yes 2. Yes, and always allow ... 3. ... auto mode 4. No` |
| ANSI in `hc read` | none (0 ESC bytes; box-drawing and Unicode only) |
| after `hc keys t5q 1` | `fg.txt` exists; meta gains `"finished":true`; main gets a task-notification user record (15:10:06) and replies |

## Step 3: background prompt

| Item | Result |
|---|---|
| status when blocked | `blocked permission "approve Bash: touch bg.txt"`, `status_ms` 1796656223573 |
| main transcript | `Agent` tool_use 15:10:18.5, result "Async agent launched" 15:10:18.76, final text 15:10:20.9. No open main call while blocked |
| subagent files | new `agent-a69c...` meta (no `finished`) written 15:10:18, jsonl mtime 15:10:23 |
| after `1` | `bg.txt` created, meta `"finished":true`, terminal state `done` |

## Step 4: gh

`hc exec sh -c '...'` printed `/opt/homebrew/bin/gh`; PATH begins `/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:...`.

## Verdicts

- The subagent's open tool_use is in its file before the terminal is blocked: **yes** (about 1 s earlier by mtime; record timestamp 15:09:35.8 vs blocked at 15:09:36.0).
- Background subagent prompts block the main terminal with no open main call: **yes** (and on this version every subagent is background, so this is the only shape). Task 7 sets `SubagentApproval.backgroundPromptsBlockTerminal = true`.
- terminal.read text has ANSI codes: **no**.
- gh found on hc's PATH: **yes** (`/opt/homebrew/bin/gh`).

Caveat for Task 7: since no open main `Agent` call exists in either case, "subagent prompt" must be detected from the subagent files (an unfinished `agent-*.meta.json` whose jsonl ends in an open tool_use), not from an open main-agent call.

## Residual approval races (accepted, 2026-12-08)

Allow types keys only when the live `terminal.get` `status_ms` and msg still match the prompt that was shown, and the re-check names exactly one open call. Two narrow races remain, and closing them needs Herdr support:
1. **Identical commands back to back.** Prompt B replaces A with the same msg without leaving `blocked`, so `status_ms` doesn't change. B's tool_use also lands after the re-check read. The window is about 0.5–2 s, and it needs a person answering A on the Mac at that moment.
2. **The gap between the last `terminal.get` and `terminal.keys`.** This is one round trip, about 50–300 ms.

**Herdr feature request:** a prompt id on the blocked status, or a conditional keys call, so keys are sent only if the status still matches.
