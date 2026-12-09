import Foundation

/// "now", "1m", "20m", "2h", "3d": how long since an agent's status changed, without ticking seconds.
enum CompactAge {
    static func text(since date: Date, now: Date) -> String {
        let seconds = Int(now.timeIntervalSince(date))
        switch seconds {
        case ..<60: return "now"
        case ..<3600: return "\(seconds / 60)m"
        case ..<86400: return "\(seconds / 3600)h"
        default: return "\(seconds / 86400)d"
        }
    }

    /// The same age for VoiceOver: "now", "3 minutes ago", "2 hours ago" ("3m" was read as metres).
    static func spoken(since date: Date, now: Date) -> String {
        let seconds = Int(now.timeIntervalSince(date))
        guard seconds >= 60 else { return "now" }
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .full
        f.dateTimeStyle = .numeric
        // Rounded down to the shown unit, so the words match the digits.
        let rounded: Int = switch seconds {
        case ..<3600: seconds / 60 * 60
        case ..<86400: seconds / 3600 * 3600
        default: seconds / 86400 * 86400
        }
        return f.localizedString(fromTimeInterval: -Double(rounded))
    }
}
