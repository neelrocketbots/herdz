import Foundation

/// Where a tapped link goes. One place decides, so markdown, plain text and shorthand links agree.
public enum LinkRoute: Equatable, Sendable {
    /// A `herdie-file:` link: the file preview.
    case file(FileRef)
    /// http(s), mailto, tel, sms, facetime: hand to the system, which picks the app (GitHub, Linear, Mail...) or Safari.
    case open(URL)
    /// Some other app's scheme (`slack:`, `vscode:`): ask before opening.
    case confirm(URL)
    /// `javascript:`, `data:`, `file:` and anything without a scheme.
    case ignore

    static let direct: Set<String> = ["http", "https", "mailto", "tel", "sms", "facetime"]
    static let blocked: Set<String> = ["javascript", "data", "file", "vbscript", "blob", "about"]

    public init(_ url: URL) {
        if let ref = FileRef(url: url) { self = .file(ref); return }
        guard let scheme = url.scheme?.lowercased(), !scheme.isEmpty else { self = .ignore; return }
        if Self.blocked.contains(scheme) { self = .ignore }
        else if Self.direct.contains(scheme) {
            // http(s) needs a host; the rest need something after the scheme.
            if scheme == "http" || scheme == "https" { self = (url.host?.isEmpty == false) ? .open(url) : .ignore }
            else { self = .open(url) }
        }
        else { self = .confirm(url) }
    }

    /// Short title for the confirmation: the scheme plus the host or path, e.g. `slack · open`.
    public static func confirmTitle(_ url: URL) -> String {
        let scheme = url.scheme ?? ""
        var rest = url.host ?? url.path
        if rest.isEmpty || rest == "/" { rest = url.absoluteString.dropFirst(scheme.count + 1).trimmingCharacters(in: CharacterSet(charactersIn: "/")) }
        if rest.count > 40 { rest = String(rest.prefix(40)) + "…" }
        return rest.isEmpty ? scheme : "\(scheme) · \(rest)"
    }
}
