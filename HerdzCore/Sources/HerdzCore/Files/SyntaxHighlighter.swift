import Foundation

public struct SyntaxToken: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case plain, keyword, string, comment, number }
    public var kind: Kind
    public var text: String
    public init(_ kind: Kind, _ text: String) { self.kind = kind; self.text = text }
}

/// Just enough of a language to colour it: keywords, comments, string quotes.
public struct SyntaxLanguage: Equatable, Sendable {
    public var keywords: Set<String>
    public var lineComment: String?
    public var blockComment: (open: String, close: String)?
    public var quotes: Set<Character>
    public var caseInsensitive = false

    public static func == (a: Self, b: Self) -> Bool {
        a.keywords == b.keywords && a.lineComment == b.lineComment && a.blockComment?.open == b.blockComment?.open
            && a.blockComment?.close == b.blockComment?.close && a.quotes == b.quotes && a.caseInsensitive == b.caseInsensitive
    }

    var colours: Bool { !keywords.isEmpty || lineComment != nil || blockComment != nil || !quotes.isEmpty }

    public static let plain = SyntaxLanguage(keywords: [], lineComment: nil, blockComment: nil, quotes: [])
    public static let swift = SyntaxLanguage(keywords: [
        "let", "var", "func", "if", "else", "guard", "return", "import", "struct", "class", "enum", "protocol",
        "extension", "case", "switch", "default", "for", "in", "while", "repeat", "break", "continue", "throw",
        "throws", "try", "catch", "async", "await", "public", "private", "internal", "fileprivate", "open",
        "static", "final", "init", "deinit", "self", "Self", "super", "nil", "true", "false", "where", "as", "is",
        "some", "any", "inout", "mutating", "nonisolated", "actor", "typealias", "defer", "do", "weak",
        "lazy", "override", "get", "set", "didSet", "willSet",
    ], lineComment: "//", blockComment: ("/*", "*/"), quotes: ["\""])
    public static let javascript = SyntaxLanguage(keywords: [
        "const", "let", "var", "function", "return", "if", "else", "for", "while", "do", "switch", "case",
        "default", "break", "continue", "new", "this", "class", "extends", "import", "export", "from", "as",
        "async", "await", "try", "catch", "finally", "throw", "typeof", "instanceof", "in", "of", "null",
        "undefined", "true", "false", "interface", "type", "enum", "implements", "public", "private",
        "protected", "readonly", "static", "yield", "void", "delete",
    ], lineComment: "//", blockComment: ("/*", "*/"), quotes: ["\"", "'", "`"])
    /// C, C++, Objective-C, Java, Kotlin, Go, Rust, C#, PHP, Scala, Dart: one shared keyword list.
    public static let cFamily = SyntaxLanguage(keywords: [
        "if", "else", "for", "while", "do", "return", "switch", "case", "default", "break", "continue", "class",
        "struct", "enum", "const", "static", "public", "private", "protected", "new", "try", "catch", "throw",
        "true", "false", "null", "nil", "void", "int", "func", "fn", "let", "var", "mut", "impl", "trait", "pub",
        "use", "mod", "package", "import", "interface", "type", "go", "defer", "select", "chan", "map", "range",
        "self", "this", "super", "match", "where", "async", "await", "val", "fun", "object", "override",
        "#include", "#define", "#import",
    ], lineComment: "//", blockComment: ("/*", "*/"), quotes: ["\"", "'"])
    public static let python = SyntaxLanguage(keywords: [
        "def", "class", "return", "if", "elif", "else", "for", "while", "in", "not", "and", "or", "is", "None",
        "True", "False", "import", "from", "as", "with", "try", "except", "finally", "raise", "lambda", "yield",
        "pass", "break", "continue", "global", "nonlocal", "async", "await", "self",
    ], lineComment: "#", blockComment: nil, quotes: ["\"", "'"])
    public static let ruby = SyntaxLanguage(keywords: [
        "def", "end", "class", "module", "if", "elsif", "else", "unless", "case", "when", "while", "until", "do",
        "return", "yield", "self", "nil", "true", "false", "require", "begin", "rescue", "ensure",
    ], lineComment: "#", blockComment: nil, quotes: ["\"", "'"])
    public static let shell = SyntaxLanguage(keywords: [
        "if", "then", "else", "elif", "fi", "for", "in", "do", "done", "case", "esac", "while", "until",
        "function", "return", "local", "export", "exit", "set", "unset", "source",
    ], lineComment: "#", blockComment: nil, quotes: ["\"", "'"])
    /// YAML, TOML, INI.
    public static let config = SyntaxLanguage(keywords: ["true", "false", "null", "yes", "no"], lineComment: "#", blockComment: nil, quotes: ["\"", "'"])
    public static let json = SyntaxLanguage(keywords: ["true", "false", "null"], lineComment: nil, blockComment: nil, quotes: ["\""])
    public static let css = SyntaxLanguage(keywords: [], lineComment: nil, blockComment: ("/*", "*/"), quotes: ["\"", "'"])
    public static let sql = SyntaxLanguage(keywords: [
        "select", "from", "where", "insert", "into", "update", "delete", "create", "table", "join", "left",
        "right", "inner", "outer", "on", "group", "by", "order", "having", "limit", "and", "or", "not", "null",
        "as", "values", "set", "alter", "drop", "index", "primary", "key",
    ], lineComment: "--", blockComment: ("/*", "*/"), quotes: ["'", "\""], caseInsensitive: true)

    public static func forPath(_ path: String) -> SyntaxLanguage {
        let name = (path as NSString).lastPathComponent
        if ["Makefile", "Dockerfile", "Brewfile", "Justfile", ".zshrc", ".env"].contains(name) { return .shell }
        if ["Gemfile", "Podfile", "Rakefile"].contains(name) { return .ruby }
        switch (path as NSString).pathExtension.lowercased() {
        case "swift": return .swift
        case "js", "jsx", "ts", "tsx", "mjs", "cjs", "vue", "svelte": return .javascript
        case "c", "h", "m", "mm", "cc", "cpp", "hpp", "java", "kt", "kts", "go", "rs", "cs", "php", "scala", "dart", "gradle", "proto":
            return .cFamily
        case "py": return .python
        case "rb", "rake": return .ruby
        case "sh", "bash", "zsh", "fish", "env": return .shell
        case "yml", "yaml", "toml", "ini": return .config
        case "json", "jsonl": return .json
        case "css", "scss", "less": return .css
        case "sql": return .sql
        default: return .plain
        }
    }

    /// A fenced code block's info string (` ```ts `) to a language.
    public static func named(_ name: String?) -> SyntaxLanguage {
        guard let name = name?.lowercased().split(separator: " ").first.map(String.init), !name.isEmpty else { return .plain }
        let alias = ["typescript": "ts", "javascript": "js", "python": "py", "shell": "sh", "console": "sh",
                     "ruby": "rb", "rust": "rs", "kotlin": "kt", "golang": "go", "objc": "m", "objective-c": "m",
                     "csharp": "cs", "c++": "cpp"]
        return forPath("x." + (alias[name] ?? name))
    }
}

/// Line-at-a-time colouring for the file preview and chat code blocks. No parsing: keywords, strings,
/// comments and numbers only. Block comments carry over between lines through `inBlockComment`.
public enum SyntaxHighlighter {
    /// Longer lines (minified files) are shown plain: colouring them costs more than it helps.
    public static let maxLineLength = 2_000

    public static func highlight(_ lines: [String], _ language: SyntaxLanguage) -> [[SyntaxToken]] {
        var inBlock = false
        return lines.map { tokens($0, language, inBlockComment: &inBlock) }
    }

    public static func tokens(_ line: String, _ lang: SyntaxLanguage, inBlockComment: inout Bool) -> [SyntaxToken] {
        if line.isEmpty { return [] }
        guard lang.colours, line.utf8.count <= maxLineLength * 4, line.count <= maxLineLength else { return [SyntaxToken(.plain, line)] }
        let chars = Array(line)
        var out: [SyntaxToken] = []
        var plain = ""
        func emit(_ kind: SyntaxToken.Kind, _ range: Range<Int>) {
            if !plain.isEmpty { out.append(SyntaxToken(.plain, plain)); plain = "" }
            out.append(SyntaxToken(kind, String(chars[range])))
        }
        var i = 0
        if inBlockComment, let block = lang.blockComment {
            guard let end = find(block.close, in: chars, from: 0) else { return [SyntaxToken(.comment, line)] }
            emit(.comment, 0..<end)
            i = end
            inBlockComment = false
        }
        while i < chars.count {
            let c = chars[i]
            if let lc = lang.lineComment, starts(lc, in: chars, at: i), lc != "#" || i == 0 || chars[i - 1].isWhitespace {
                emit(.comment, i..<chars.count)
                break
            }
            if let block = lang.blockComment, starts(block.open, in: chars, at: i) {
                if let end = find(block.close, in: chars, from: i + block.open.count) {
                    emit(.comment, i..<end)
                    i = end
                } else {
                    emit(.comment, i..<chars.count)
                    inBlockComment = true
                    break
                }
                continue
            }
            if lang.quotes.contains(c) {
                var j = i + 1
                while j < chars.count, chars[j] != c { j += chars[j] == "\\" ? 2 : 1 }
                let end = min(j + 1, chars.count)
                emit(.string, i..<end)
                i = end
                continue
            }
            if c.isNumber, i == 0 || !isIdentifier(chars[i - 1]) {
                var j = i
                while j < chars.count, chars[j].isHexDigit || chars[j] == "." || chars[j] == "_" || chars[j] == "x" { j += 1 }
                emit(.number, i..<j)
                i = j
                continue
            }
            if c.isLetter || c == "_" || c == "#" {
                var j = i + 1
                while j < chars.count, isIdentifier(chars[j]) { j += 1 }
                let word = String(chars[i..<j])
                if lang.keywords.contains(lang.caseInsensitive ? word.lowercased() : word) {
                    emit(.keyword, i..<j)
                } else {
                    plain += word
                }
                i = j
                continue
            }
            plain.append(c)
            i += 1
        }
        if !plain.isEmpty { out.append(SyntaxToken(.plain, plain)) }
        return out
    }

    private static func isIdentifier(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "_" }

    private static func starts(_ s: String, in chars: [Character], at i: Int) -> Bool {
        let p = Array(s)
        return i + p.count <= chars.count && chars[i..<(i + p.count)].elementsEqual(p)
    }

    /// Index just past the first `s` at or after `from`.
    private static func find(_ s: String, in chars: [Character], from: Int) -> Int? {
        let p = Array(s)
        guard from <= chars.count - p.count else { return nil }
        for i in from...(chars.count - p.count) where chars[i..<(i + p.count)].elementsEqual(p) { return i + p.count }
        return nil
    }
}
