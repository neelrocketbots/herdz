import Foundation

/// The keys a Claude Code dialog asks for beyond arrows, Enter and Esc: a letter its hint line names
/// (`s to use this session only`) and the digits of its numbered options (`2. Opus 5.5`). The dialog sheet adds them.
public enum DialogHints {
    public static func keys(in lines: [String]) -> [String] {
        var letters: [String] = []
        var digits: [String] = []
        for line in lines {
            for segment in line.split(separator: "·") {
                let words = segment.split(whereSeparator: \.isWhitespace)
                guard words.count >= 3, words[1] == "to", words[0].count == 1,
                      let c = words[0].first, c.isLetter, c.isLowercase || c.isNumber else { continue }
                let key = String(c)
                if !letters.contains(key) { letters.append(key) }
            }
            if let digit = optionDigit(line), !digits.contains(digit) { digits.append(digit) }
        }
        return letters + digits
    }

    /// `❯ 1. Default`, `  2. Opus`: a line that starts (after a pointer) with one digit, a dot and a space.
    static func optionDigit(_ line: String) -> String? {
        let rest = line.drop { $0.isWhitespace || "❯›>▸*".contains($0) }
        guard let d = rest.first, d.isASCII, d.isNumber, d != "0" else { return nil }
        let after = rest.dropFirst()
        guard after.hasPrefix(". ") else { return nil }
        return String(d)
    }
}
