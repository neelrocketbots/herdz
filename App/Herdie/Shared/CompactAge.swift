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
}
