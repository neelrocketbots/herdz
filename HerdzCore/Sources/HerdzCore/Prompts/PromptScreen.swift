import Foundation

/// What a Claude Code prompt shows on screen, from `terminal.read` text: its numbered rows, the `❯` cursor,
/// checkboxes, the question tab bar, the current question and the review page. Reads both the 2.1.337 layout
/// (`←  ☐ Colour  ☒ Size  ✔ Submit  →`, rules, a `Chat about this` row, review `● Q` / `→ A`) and the 2.1.339 one
/// (`Ask  Colour ✔   Size   Submit`, review `Colour:    Purple`).
/// hc sends no colours, so only layout and wording tell these apart. A screen that doesn't parse has no rows,
/// and nothing is pressed on it. This is the one parser of a prompt's rows: `allowOnceKey` reads them too.
public struct PromptScreen: Equatable, Sendable {
    public struct Row: Equatable, Sendable {
        public var number: Int
        /// The row's first line, checkbox removed. A long label wraps; only its first line is here.
        public var label: String
        /// `[✔]` true, `[ ]` false; nil when the row has no checkbox.
        public var checked: Bool?
        public init(number: Int, label: String, checked: Bool? = nil) {
            self.number = number; self.label = label; self.checked = checked
        }
    }

    public struct Tab: Equatable, Sendable {
        public var title: String
        public var answered: Bool
        public init(title: String, answered: Bool) { self.title = title; self.answered = answered }
    }

    /// One line of the review page: what the screen calls the question (its text on 2.1.337, its header on
    /// 2.1.339) and the answer.
    public struct ReviewEntry: Equatable, Sendable {
        public var key: String
        public var answer: String
    }

    public var rows: [Row] = []
    /// The row under `❯`; nil when the cursor is elsewhere (a multiSelect's `Submit` / `Next` row), or there are no
    /// rows. After the type row of a multiSelect is chosen the cursor stays on row 1 until a character is typed.
    public var highlighted: Int?
    /// The cursor is on a multiSelect question's unnumbered `Submit` (single question) or `Next` row.
    public var onSubmitRow = false
    /// The question tab bar, Submit left out. Empty without one (a lone question has none).
    public var tabs: [Tab] = []
    /// The text between the question header and the first row, lines joined by a space; nil without a header.
    public var question: String?
    /// The text between the header and the rows of the review page; nil when this isn't the review page.
    public var review: String?
    /// The review page, line by line.
    public var reviewEntries: [ReviewEntry] = []
    /// The entries are named by tab header (2.1.339), not by question text (2.1.337).
    public var reviewByHeader = false
    /// The footer below the rows offers `Tab to amend`.
    public var offersAmend = false
    /// The bottom of the screen, blank edges trimmed, for the fallback card.
    public var lines: [String] = []
    /// The prompt itself: from the line after the nearest full-width `─` rule above the rows down to the line before
    /// row 1, blank edges trimmed (`Create file`, `p2.txt`, the content, `Do you want to create p2.txt?`). Empty
    /// without rows or without that rule.
    public var promptBlock: [String] = []

    public static let lineCount = 30
    /// How far above the first row the question header may be.
    static let headerReach = 12
    static let reviewTitle = "Review your answers"
    static let submitAnswers = "Submit answers"
    /// The plan prompt's plain one-time yes (`1` there turns on auto mode, so it is never assumed).
    public static let planApproveLabel = "Yes, manually approve edits"
    /// A label that wraps shows only its start: that start counts when it is at least this long.
    static let wrapMinimum = 12

    public init() {}

    public func row(_ number: Int) -> Row? { rows.first { $0.number == number } }

    /// The plain `No` row of a permission prompt; nil when there is none (WebFetch's No takes a note by itself).
    public var noRow: Int? { rows.last { $0.label == "No" }?.number }

    /// The digit for a plain, one-time "yes": `Yes`, or on a plan prompt `Yes, manually approve edits`.
    /// Nil when the screen offers neither, so nothing that changes modes or writes rules is pressed.
    public static func allowOnceKey(_ screen: String) -> String? {
        let parsed = parse(screen)
        // The cursor must be on a numbered row, and a checkbox row is a question's, never a permission's.
        guard parsed.highlighted != nil else { return nil }
        return parsed.rows.first { $0.checked == nil && ($0.label == "Yes" || $0.label.hasPrefix(planApproveLabel)) }
            .map { String($0.number) }
    }

    public static func parse(_ text: String) -> PromptScreen {
        let all = ScreenText.lines(text)
        var screen = PromptScreen()
        screen.lines = ClaudeScreen.trimBlankEdges(Array(all.suffix(lineCount)))

        // The last block numbered 1, 2, 3… from the bottom; numbered lines above it (a plan, a file) are not rows.
        var block: [(index: Int, row: Row, cursor: Bool)] = []
        var submitCursor = false
        for i in all.indices.reversed() {
            if isSubmitCursor(all[i]) {
                if followsCheckboxRow(all, i) { submitCursor = true }
                continue
            }
            guard let (row, cursor) = rowLine(all[i]) else { continue }
            if let first = block.first, row.number != first.row.number - 1 { block = []; submitCursor = false }
            block.insert((i, row, cursor), at: 0)
            if row.number == 1 { break }
        }
        let cursorRow = block.first { $0.cursor }?.row.number
        guard let first = block.first, first.row.number == 1, let last = block.last, cursorRow != nil || submitCursor else {
            return screen
        }
        screen.rows = block.map(\.row)
        screen.highlighted = cursorRow
        screen.onSubmitRow = cursorRow == nil
        screen.offersAmend = all[(last.index + 1)...].contains { $0.contains("Tab to amend") }
        if let top = all[..<first.index].lastIndex(where: ClaudeScreen.isRule) {
            screen.promptBlock = ClaudeScreen.trimBlankEdges(Array(all[(top + 1)..<first.index]))
        }
        readHeader(all, firstRow: first.index, into: &screen)
        return screen
    }

    /// A `❯ Submit` / `❯ Next` line counts only straight under a checkbox row (blank and description lines, which
    /// are indented deeper than rows, may sit between): a multiSelect's own last row, not stray text.
    static func followsCheckboxRow(_ all: [String], _ index: Int) -> Bool {
        var j = index - 1
        while j >= 0 {
            let line = all[j]
            if let (row, _) = rowLine(line) { return row.checked != nil }
            let indent = line.prefix { $0 == " " }.count
            if !line.isEmpty, indent < 5 { return false }
            j -= 1
        }
        return false
    }

    /// The question header (a tab bar, or `☐ Header` / `Ask · Header` for a lone question) a few lines above the
    /// first row, and the text between it and the rows. A rule line on the way up means there is none.
    private static func readHeader(_ all: [String], firstRow: Int, into screen: inout PromptScreen) {
        let range = max(0, firstRow - headerReach)..<firstRow
        // A header sits right under a rule; a `☐ task` line or an `Ask  …` line elsewhere (a preview) is not one.
        func qualifies(_ i: Int) -> Bool { isHeader(all[i]) && i > 0 && ClaudeScreen.isRule(all[i - 1]) }
        guard let header = range.reversed().first(where: { qualifies($0) || ClaudeScreen.isRule(all[$0]) }),
              qualifies(header) else { return }
        let between = all[(header + 1)..<firstRow].map { $0.trimmingCharacters(in: .whitespaces) }
        if between.contains(where: { $0.first.flatMap(mark) != nil }) { return }
        screen.tabs = tabBar(all[header]) ?? []
        var text = all[(header + 1)..<firstRow].map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let titled = text.first == reviewTitle
        if titled { text.removeFirst() }
        let submits = squash(screen.rows.first?.label ?? "") == squash(submitAnswers)
        if titled || submits {
            screen.review = text.joined(separator: "\n")
            screen.reviewEntries = reviewEntries(text)
            screen.reviewByHeader = !text.contains { $0.hasPrefix("●") }
        } else if !text.isEmpty {
            screen.question = text.joined(separator: " ")
        }
    }

    /// 2.1.337: `● Which colour?` then `→ Red`. 2.1.339: `Colour:    Red`. A wrapped line continues the last entry.
    static func reviewEntries(_ text: [String]) -> [ReviewEntry] {
        var entries: [ReviewEntry] = []
        let old = text.contains { $0.hasPrefix("●") }
        for line in text {
            if old {
                if line.hasPrefix("●") {
                    entries.append(ReviewEntry(key: String(line.dropFirst()).trimmingCharacters(in: .whitespaces), answer: ""))
                } else if line.hasPrefix("→"), !entries.isEmpty {
                    entries[entries.count - 1].answer = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
                } else if !entries.isEmpty {
                    if entries[entries.count - 1].answer.isEmpty { entries[entries.count - 1].key += " " + line }
                    else { entries[entries.count - 1].answer += " " + line }
                }
            } else if let colon = line.range(of: ":  ") {
                entries.append(ReviewEntry(key: String(line[..<colon.lowerBound]),
                                           answer: line[colon.upperBound...].trimmingCharacters(in: .whitespaces)))
            } else if !entries.isEmpty {
                entries[entries.count - 1].answer += " " + line
            }
        }
        return entries
    }

    static func isHeader(_ line: String) -> Bool {
        if tabBar(line) != nil { return true }
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("Ask · ") { return true }
        guard let first = t.first, let mark = mark(first), mark != "✔" else { return false }
        return t.dropFirst().first == " " && !t.contains("→")
    }

    /// `☐` / `☒` / `✔`, with any variation selector dropped; nil for other characters.
    static func mark(_ c: Character) -> Character? {
        guard let scalar = c.unicodeScalars.first else { return nil }
        let base = Character(scalar)
        return ["☐", "☒", "✔"].contains(base) ? base : nil
    }

    /// The question tabs (Submit left out); nil for any other line. Two layouts:
    /// `←  ☐ Colour  ☒ Size  ✔ Submit  →` (2.1.337) and `Ask  Colour ✔   Size   Submit` (2.1.339).
    static func tabBar(_ line: String) -> [Tab]? {
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("Ask  ") { return askTabs(String(t.dropFirst(3))) }
        guard t.hasPrefix("←"), t.hasSuffix("→") else { return nil }
        var tabs: [Tab] = []
        var marker: Character?
        var title = ""
        func close() {
            if let marker, marker != "✔" { tabs.append(Tab(title: title.trimmingCharacters(in: .whitespaces), answered: marker == "☒")) }
        }
        for c in t.dropFirst().dropLast() {
            if let m = mark(c) { close(); marker = m; title = "" } else { title.append(c) }
        }
        close()
        return tabs
    }

    /// `Colour ✔   Toppings   Submit`: titles apart by two or more spaces, a tick after an answered one.
    private static func askTabs(_ s: String) -> [Tab] {
        var items = s.components(separatedBy: "  ").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if items.last == "Submit" { items.removeLast() }
        return items.map { item in
            if let last = item.last, mark(last) == "✔" {
                return Tab(title: String(item.dropLast()).trimmingCharacters(in: .whitespaces), answered: true)
            }
            return Tab(title: item, answered: false)
        }
    }

    /// `  2. Ham`, `❯ 1. [✔] Cheese`: the row and whether the cursor is on it.
    static func rowLine(_ line: String) -> (Row, Bool)? {
        var s = Substring(line).drop { $0 == " " }
        var cursor = false
        if s.first == "❯" { cursor = true; s = s.dropFirst().drop { $0 == " " || $0 == "\u{a0}" } }
        let digits = s.prefix { $0.isASCII && $0.isNumber }
        guard !digits.isEmpty, digits.count <= 2, let n = Int(digits) else { return nil }
        s = s.dropFirst(digits.count)
        guard s.hasPrefix(". ") else { return nil }
        var label = s.dropFirst(2).trimmingCharacters(in: .whitespaces)
        var checked: Bool?
        if label.first == "[", let close = label.firstIndex(of: "]"), label.distance(from: label.startIndex, to: close) <= 3 {
            checked = !label[label.index(after: label.startIndex)..<close].allSatisfy { $0 == " " }
            label = label[label.index(after: close)...].trimmingCharacters(in: .whitespaces)
        }
        guard !label.isEmpty || checked != nil else { return nil }
        return (Row(number: n, label: label, checked: checked), cursor)
    }

    /// `❯    Submit` / `❯    Next`: the cursor on a multiSelect's unnumbered last row.
    static func isSubmitCursor(_ line: String) -> Bool {
        let s = Substring(line).drop { $0 == " " }
        guard s.first == "❯" else { return false }
        let rest = s.dropFirst().trimmingCharacters(in: .whitespaces)
        return rest == "Submit" || rest == "Next"
    }

    /// No whitespace at all: the screen wraps long text, at times mid-word.
    public static func squash(_ s: String) -> String { s.filter { !$0.isWhitespace } }

    /// Runs of whitespace become one space, ends trimmed: for typed text, where a lost space matters.
    public static func collapse(_ s: String) -> String { ScreenText.collapseWhitespace(s) }

    /// A row's first line against the expected label (or its start, with `prefix`). A label that wraps shows only
    /// its start: that counts when at least `wrapMinimum` characters of it match.
    public static func labelMatches(_ shown: String, _ expected: String, prefix: Bool) -> Bool {
        let a = squash(shown), b = squash(expected)
        guard !a.isEmpty, !b.isEmpty else { return false }
        if prefix ? a.hasPrefix(b) : a == b { return true }
        return a.count >= wrapMinimum && b.hasPrefix(a)
    }

    public func satisfies(_ check: ScreenCheck) -> Bool {
        switch check {
        case .noRead: return true
        case .all(let checks): return checks.allSatisfy { satisfies($0) }
        case .not(let inner): return !satisfies(inner)
        case .tabAnswered(let title):
            return tabs.first { Self.squash($0.title) == Self.squash(title) }?.answered ?? false
        case .row(let n, let label, let prefix): return row(n).map { Self.labelMatches($0.label, label, prefix: prefix) } ?? false
        case .highlighted(let n): return highlighted == n
        case .onSubmitRow: return onSubmitRow
        case .amendable: return offersAmend
        case .detail(let call): return call.isShown(on: self)
        case .question(let text): return question.map { Self.squash($0) == Self.squash(text) } ?? false
        case .checked(let set, let range):
            return range.allSatisfy { n in row(n)?.checked.map { $0 == set.contains(n) } ?? false }
        case .typed(let n, let text):
            guard let r = row(n), r.checked == true else { return false }
            let shown = Self.collapse(r.label), want = Self.collapse(text)
            return shown == want || (shown.count >= Self.wrapMinimum && want.hasPrefix(shown))
        case .review(let lines):
            guard review != nil else { return false }
            var next = 0
            for line in lines {
                guard let name = reviewByHeader ? line.header : line.question else { return false }
                guard let found = reviewEntries[next...].firstIndex(where: {
                    Self.squash($0.key) == Self.squash(name) && Self.collapse($0.answer) == Self.collapse(line.answer)
                }) else { return false }
                next = found + 1
            }
            return true
        }
    }
}

/// What a step needs to see on screen before its key goes.
public indirect enum ScreenCheck: Equatable, Sendable {
    /// Nothing: no read. Only for Esc, which is safe on every prompt kind hc names.
    case noRead
    case all([ScreenCheck])
    /// The inner check does not hold (e.g. the cursor is not yet on a text row a digit would type into). An unparseable
    /// screen satisfies every `.not`, so it must always sit inside `.all` beside a check that needs a parsed screen.
    case not(ScreenCheck)
    /// The question tab with this title shows as answered (`✔` / `☒`).
    case tabAnswered(String)
    /// Row `n` reads `label` (with `prefix`: starts with it).
    case row(Int, String, prefix: Bool)
    case highlighted(Int)
    case onSubmitRow
    /// The footer offers `Tab to amend`.
    case amendable
    /// The prompt block shows this unwritten call's detail (`UnwrittenCall.isShown(on:)`).
    case detail(UnwrittenCall)
    /// The current question, whitespace ignored.
    case question(String)
    /// Exactly the rows in `set` are `[✔]` among `rows`, and every row in `rows` has a checkbox.
    case checked(Set<Int>, rows: ClosedRange<Int>)
    /// Row `n` is `[✔] text`.
    case typed(Int, String)
    /// The review page lists each question with its answer, in this order.
    case review([ReviewLine])
}

public struct ReviewLine: Equatable, Sendable {
    public var question: String
    public var answer: String
    /// The question's tab title: 2.1.339's review page names each answer by it, not by the question.
    public var header: String?
    public init(question: String, answer: String, header: String? = nil) {
        self.question = question; self.answer = answer; self.header = header
    }
}
