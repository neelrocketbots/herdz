import Foundation

/// Herdle's key only works from Tailscale addresses (see `KeyInstaller.tailscaleSources`),
/// so onboarding warns when the typed host won't route over Tailscale.
public enum TailscaleHost {
    /// True for 100.64.0.0/10, fd7a:115c:a1e0::/48, `*.ts.net` names, and dotless MagicDNS short names.
    public static func isTailscale(_ host: String) -> Bool {
        var h = host.trimmingCharacters(in: .whitespaces).lowercased()
        if h.hasPrefix("["), h.hasSuffix("]") { h = String(h.dropFirst().dropLast()) }
        if h.hasSuffix(".") { h.removeLast() }
        guard !h.isEmpty else { return false }

        var v4 = in_addr()
        if inet_pton(AF_INET, h, &v4) == 1 {
            let b = withUnsafeBytes(of: v4) { Array($0) }   // network byte order
            return b[0] == 100 && b[1] & 0xC0 == 64
        }
        var v6 = in6_addr()
        if inet_pton(AF_INET6, h, &v6) == 1 {
            let b = withUnsafeBytes(of: v6) { Array($0) }
            return Array(b.prefix(6)) == [0xFD, 0x7A, 0x11, 0x5C, 0xA1, 0xE0]
        }
        if h.hasSuffix(".ts.net") { return true }
        // A name without dots only resolves through Tailscale's MagicDNS search domain.
        return !h.contains(".") && !h.contains(":")
    }
}
