#if DEBUG
import Foundation
import HerdieCore

/// `-herdiePreviewChat -herdiePreviewPrompt <kind>`: the chat blocked on one prompt kind, with a fake transcript and
/// screen (claude 2.1.337 layouts) and keys that go nowhere. Kinds: note, plan, question, questions, multiselect, fallback.
@MainActor
enum PromptPreviewData {
    struct Fake { let kind: String; let msg: String; let transcript: String; let screen: String }

    static func model() -> ChatModel? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-herdiePreviewPrompt"), i + 1 < args.count, let p = fakes[args[i + 1]] else { return nil }
        let now = Int(Date().timeIntervalSince1970)
        let store = HerdrStore()
        store.applySnapshot(seq: 1, terminals: [
            .object([
                "address": .string("t1"), "state": .string("live"), "turn": .int(3),
                "status_ms": .int(Int64(now - 5) * 1000),
                "labels": .object(["where": .string("herdie / 1")]),
                "status": .object(["app": .string("claude-code"), "state": .string("blocked"), "kind": .string(p.kind), "msg": .string(p.msg)]),
                "foreground": .object(["pid": .int(42), "name": .string("claude"), "argv": .array([.string("claude")]), "cwd": .string("/r")]),
            ]),
        ])
        let session = SessionRef(configDir: "/c", sessionID: "s1", cwd: "/r", transcriptPath: ChatPreviewData.transcriptPath, updatedAt: nil)
        var deps = ChatDeps(locate: { _ in session }, source: PreviewTranscriptSource(text: p.transcript),
                            send: { _, _ in nil }, stop: { _ in "" }, approve: { _, _, _, _ in })
        deps.answer = { _, _, _ in }
        // As on a device: without the subagent listing no call is named.
        deps.runner = TranscriptGrepRunner(text: p.transcript)
        deps.screen = { _ in p.screen }
        return ChatModel(terminalID: "t1", store: store, deps: deps)
    }

    static let user = #"{"type":"user","uuid":"u1","sessionId":"s1","message":{"role":"user","content":"Make plan-out.txt"}}"#

    static let fakes: [String: Fake] = [
        "note": Fake(kind: "permission", msg: "approve Bash: touch x.txt", transcript: user + "\n" + #"""
{"type":"assistant","uuid":"a1","sessionId":"s1","message":{"content":[{"type":"tool_use","id":"toolu_b","name":"Bash","input":{"command":"touch x.txt","description":"Create empty file x.txt"}}]}}
"""#, screen: """
 Bash command
 touch x.txt
 Do you want to proceed?
 ❯ 1. Yes
   2. Yes, and always allow access to /r from this project
   3. Yes, and switch to auto mode · auto mode handles these prompts for you
   4. No

 Esc to cancel · Tab to amend · ctrl+x r to report unwanted prompt
"""),
        "plan": Fake(kind: "permission", msg: "approve plan", transcript: user + "\n" + #"""
{"type":"assistant","uuid":"a1","sessionId":"s1","message":{"content":[{"type":"tool_use","id":"toolu_plan","name":"ExitPlanMode","input":{"plan":"# Plan: create plan-out.txt\n\n## Context\nCreate a small file `plan-out.txt` containing the word `hi`.\n\n## Steps\n1. Write `plan-out.txt` with the content `hi`.\n2. Verify: run `ls` to check that the file exists.\n","planFilePath":"/Users/me/.claude/plans/snug-leaping-micali.md"}}]}}
"""#, screen: """
   Would you like to proceed?
   ❯ 1. Yes, and use auto mode
     2. Yes, manually approve edits
     3. Tell Claude what to change
        shift+tab to approve with this feedback
   ctrl+g to edit in Vim · ~/.claude/plans/snug-leaping-micali.md
"""),
        "question": Fake(kind: "question", msg: "answer: Which colour? (Red · Green · Blue)", transcript: user + "\n" + #"""
{"type":"assistant","uuid":"a1","sessionId":"s1","message":{"content":[{"type":"tool_use","id":"toolu_q","name":"AskUserQuestion","input":{"questions":[{"question":"Which colour?","header":"Colour","multiSelect":false,"options":[{"label":"Red","description":"A warm, bold colour."},{"label":"Green","description":"A calm, natural colour."},{"label":"Blue","description":"A cool, steady colour."}]}]}}]}}
"""#, screen: """
 ☐ Colour
Which colour?
❯ 1. Red
  2. Green
  3. Blue
  4. Type something.
  5. Chat about this
Enter to select · ↑/↓ to navigate · Esc to cancel
"""),
        "questions": Fake(kind: "question", msg: "answer: Which colour? (Red · Green)", transcript: user + "\n" + #"""
{"type":"assistant","uuid":"a1","sessionId":"s1","message":{"content":[{"type":"tool_use","id":"toolu_q2","name":"AskUserQuestion","input":{"questions":[{"question":"Which colour?","header":"Colour","multiSelect":false,"options":[{"label":"Red","description":"A warm, bold colour."},{"label":"Green","description":"A calm, natural colour."}]},{"question":"Which toppings?","header":"Toppings","multiSelect":true,"options":[{"label":"Cheese","description":"Melted and stretchy."},{"label":"Ham","description":"Savoury sliced meat."}]}]}}]}}
"""#, screen: """
←  ☐ Colour  ☐ Toppings  ✔ Submit  →
Which colour?
❯ 1. Red
  2. Green
  3. Type something.
  4. Chat about this
Enter to select · Tab/Arrow keys to navigate · Esc to cancel
"""),
        "multiselect": Fake(kind: "question", msg: "answer: Which toppings? (Cheese · Ham · Olives · Onion)", transcript: user + "\n" + #"""
{"type":"assistant","uuid":"a1","sessionId":"s1","message":{"content":[{"type":"tool_use","id":"toolu_m","name":"AskUserQuestion","input":{"questions":[{"question":"Which toppings?","header":"Toppings","multiSelect":true,"options":[{"label":"Cheese","description":"Melted and stretchy."},{"label":"Ham","description":"Savoury sliced meat."},{"label":"Olives","description":"Salty and briny."},{"label":"Onion","description":"Sharp and sweet when cooked."}]}]}}]}}
"""#, screen: """
─────────────────────────────────────────────────────────────────────
←  ☐ Toppings  ✔ Submit  →

Which toppings?

❯ 1. [ ] Cheese
  2. [ ] Ham
  3. [ ] Olives
  4. [ ] Onion
  5. [ ] Type something
     Submit
─────────────────────────────────────────────────────────────────────
  6. Chat about this
Enter to select · ↑/↓ to navigate · Esc to cancel
"""),
        "fallback": Fake(kind: "trust", msg: "Do you trust this folder?", transcript: user, screen: """
 Do you trust the files in this folder?

 /Users/me/Downloads/unknown-repo

 ❯ 1. Yes, proceed
   2. No, exit

 Enter to confirm · Esc to cancel
"""),
    ]
}
#endif
