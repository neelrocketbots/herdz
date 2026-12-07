/// Quoting for commands sent over SSH. sshd runs them through the user's login shell, which may be
/// fish or zsh rather than sh, so Herdie sends `/bin/sh -c '<POSIX script>'` and quotes with this.
public enum ShellQuote {
    /// One shell word, literal in sh, bash, zsh and fish: single-quoted, with `'` and `\`
    /// moved outside the quotes (`'\''`, `'\\'`), since fish treats `\'` and `\\` inside single quotes as escapes.
    public static func single(_ s: String) -> String {
        var out = "'"
        for c in s {
            switch c {
            case "'": out += #"'\''"#
            case "\\": out += #"'\\'"#
            default: out.append(c)
            }
        }
        return out + "'"
    }

    /// Runs a POSIX script under /bin/sh whatever the login shell is.
    public static func sh(_ script: String) -> String { "/bin/sh -c " + single(script) }
}
