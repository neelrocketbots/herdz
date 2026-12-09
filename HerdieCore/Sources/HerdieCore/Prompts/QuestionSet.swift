import Foundation

/// One AskUserQuestion question, from the JSONL `tool_use` (the screen can cut or wrap it).
public struct Question: Equatable, Sendable {
    public struct Option: Equatable, Sendable {
        public var label: String
        public var description: String?
        public init(label: String, description: String?) { self.label = label; self.description = description }
    }
    public var header: String
    public var question: String
    public var multiSelect: Bool
    public var options: [Option]

    public init(header: String, question: String, multiSelect: Bool, options: [Option]) {
        self.header = header; self.question = question; self.multiSelect = multiSelect; self.options = options
    }

    /// The rows Claude Code adds after the options: "Type something" (free text), then "Chat about this".
    public var otherRow: Int { options.count + 1 }
    public var chatRow: Int { options.count + 2 }
    /// The "Type something" row (its label differs per build) is found by position, never by label.
    public static let chatLabel = "Chat about this"
    /// The review page's submit row. A multiSelect's own last row may read "Next" instead (when more questions follow).
    public static let submitLabel = PromptScreen.submitAnswers

    /// How the review page writes an answer: the label, the typed text, or the picks in option order joined by ", "
    /// with the typed text last.
    public func display(_ answer: QuestionAnswer) -> String {
        func label(_ k: Int) -> String? { options.indices.contains(k - 1) ? options[k - 1].label : nil }
        switch answer {
        case .option(let k): return label(k) ?? ""
        case .other(let text): return text
        case .multi(let picks, let other):
            return (picks.sorted().compactMap(label) + (other.map { [$0] } ?? [])).joined(separator: ", ")
        }
    }
}

public enum QuestionAnswer: Equatable, Sendable {
    /// A 1-based option of a single-select question.
    case option(Int)
    /// A single-select question's typed answer.
    case other(String)
    /// A multiSelect question's picks (1-based) and typed text.
    case multi(Set<Int>, other: String?)
}

/// The questions of one AskUserQuestion call, when Herdie can drive all of them; nil otherwise (the card falls back).
public struct QuestionSet: Equatable, Sendable {
    public var questions: [Question]

    public static let maxQuestions = 4
    /// "Chat about this" is option count + 2 and must stay one digit.
    public static let maxOptions = 7
    /// Task 0 (S3): a force-sent "Other" answers a question and moves to the next tab.
    public static let otherInMultiQuestion = true
    /// Task 0 (S4): Enter on a multiSelect's Submit row moves to the next question.
    public static let typedTextInMultiQuestion = true

    public init?(call: ToolCall) {
        guard call.name == "AskUserQuestion", call.input[TranscriptParser.truncatedKey] != .bool(true),
              let list = call.input["questions"]?.arrayValue, (1...Self.maxQuestions).contains(list.count) else { return nil }
        var questions: [Question] = []
        for item in list {
            guard let text = item["question"]?.stringValue, !text.trimmingCharacters(in: .whitespaces).isEmpty,
                  let raw = item["options"]?.arrayValue, (1...Self.maxOptions).contains(raw.count) else { return nil }
            var options: [Question.Option] = []
            var seen = Set<String>()
            for o in raw {
                guard let label = o["label"]?.stringValue, !label.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
                // Rows are told apart by label on the screen.
                guard seen.insert(PromptScreen.squash(label).lowercased()).inserted else { return nil }
                options.append(Question.Option(label: label, description: o["description"]?.stringValue))
            }
            var multi = false
            if case .bool(let b)? = item["multiSelect"] { multi = b }
            questions.append(Question(header: item["header"]?.stringValue ?? "", question: text, multiSelect: multi, options: options))
        }
        // The screen checks tell questions apart by their text.
        guard Set(questions.map { PromptScreen.squash($0.question) }).count == questions.count else { return nil }
        self.questions = questions
    }

    /// Claude Code shows a tab bar and a review page for several questions, or for any multiSelect.
    public var hasReview: Bool { questions.count > 1 || questions.contains(where: \.multiSelect) }

    /// Whether question `index` can take typed text here (Task 0 decides for calls with several questions).
    public func allowsOther(at index: Int) -> Bool {
        guard questions.count > 1 else { return true }
        return questions[index].multiSelect ? Self.typedTextInMultiQuestion : Self.otherInMultiQuestion
    }

    /// One answer per question, each one the screen can take: a real option, one-line text, typeable multiSelect text,
    /// and never an empty multiSelect.
    public func isValid(_ answers: [QuestionAnswer]) -> Bool {
        guard answers.count == questions.count else { return false }
        for (i, (q, a)) in zip(questions, answers).enumerated() {
            switch a {
            case .option(let k):
                guard !q.multiSelect, q.options.indices.contains(k - 1) else { return false }
            case .other(let text):
                guard !q.multiSelect, allowsOther(at: i), !text.isEmpty, text == PromptText.singleLine(text) else { return false }
            case .multi(let picks, let other):
                guard q.multiSelect, picks.allSatisfy({ q.options.indices.contains($0 - 1) }) else { return false }
                if let other { guard allowsOther(at: i), TypedKeys.names(for: other) != nil else { return false } }
                guard !picks.isEmpty || other != nil else { return false }
            }
        }
        return true
    }

    public func reviewLines(_ answers: [QuestionAnswer]) -> [ReviewLine] {
        zip(questions, answers).map { ReviewLine(question: $0.question, answer: $0.display($1), header: $0.header) }
    }
}

/// What the question card holds for one question until Submit.
public struct QuestionDraft: Equatable, Sendable {
    public var pick: Int?
    public var picks: Set<Int> = []
    public var other = ""
    /// Single select: the typed answer was chosen over `pick`.
    public var usesOther = false
    public init() {}

    /// Nil until the question has an answer the screen can take.
    public func answer(for q: Question) -> QuestionAnswer? {
        let text = PromptText.singleLine(other)
        if q.multiSelect {
            let typed: String? = text.isEmpty ? nil : TypedKeys.typable(text)
            if let typed, TypedKeys.names(for: typed) == nil { return nil }
            guard !picks.isEmpty || typed != nil else { return nil }
            return .multi(picks, other: typed)
        }
        if usesOther { return text.isEmpty ? nil : .other(text) }
        guard let pick, q.options.indices.contains(pick - 1) else { return nil }
        return .option(pick)
    }
}

public enum PromptText {
    /// Notes, feedback and typed answers go with one Enter at the end: a newline inside would submit early.
    public static func singleLine(_ s: String) -> String {
        ScreenText.collapseWhitespace(s)
    }
}

/// hc key names that type `text` one key at a time, for a multiSelect's "Type something" row (a force-send there
/// leaves the row unchecked and Claude drops the text). Nil when a character has no name hc is known to type.
public enum TypedKeys {
    /// Characters with a key name of their own (spike, 2.1.339). Punctuation hc names by the character itself;
    /// `?` is not here: hc rejects it (invalid_params).
    static let named: [Character: String] = [" ": "space", ".": ".", ",": ",", "-": "-", "'": "'", "/": "/"]

    /// `text` as it will be typed: a capital first letter lowercased (the first key must be a lowercase letter), so
    /// "Mush" just works and nobody has to learn the rule.
    public static func typable(_ text: String) -> String {
        guard let first = text.first, first.isASCII, first.isUppercase else { return text }
        return first.lowercased() + text.dropFirst()
    }

    /// Why `text` can't be typed, in a few words; nil when it can (after `typable`).
    public static func problem(in text: String) -> String? {
        let t = typable(text)
        guard !t.isEmpty, names(for: t) == nil else { return nil }
        guard let first = t.first, first.isASCII, first.isLetter else { return "Start with a letter" }
        if let bad = t.first(where: { c in named[c] == nil && !(c.isASCII && (c.isLetter || c.isNumber)) }) {
            return "Can’t type “\(bad)”"
        }
        return "Can’t type this"
    }

    public static func names(for text: String) -> [String]? {
        // The cursor stays on row 1 until a letter is typed, so a digit first may toggle an option, and a capital
        // (`shift+<letter>`) was never verified as a first key: the first character is a lowercase ASCII letter.
        // A space just after the row is chosen leaves no leading space, and a trailing one is refused too.
        guard let first = text.first, first.isASCII, first.isLowercase, first.isLetter, text.last != " " else { return nil }
        var keys: [String] = []
        for c in text {
            if let name = named[c] { keys.append(name); continue }
            guard c.isASCII else { return nil }
            if c.isNumber || c.isLowercase { keys.append(String(c)) }
            // A bare capital types lowercase in hc; `shift+<letter>` types the capital.
            else if c.isUppercase { keys.append("shift+" + c.lowercased()) }
            else { return nil }
        }
        return keys
    }
}
