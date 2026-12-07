public enum HCVersion {
    public static let minimum = HerdleCore.minimumHCVersion

    public static func isSupported(_ version: String) -> Bool { compare(version, minimum) >= 0 }

    /// Numeric compare of dotted versions; a `-suffix` is ignored.
    public static func compare(_ a: String, _ b: String) -> Int {
        let pa = parts(a), pb = parts(b)
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0, y = i < pb.count ? pb[i] : 0
            if x != y { return x < y ? -1 : 1 }
        }
        return 0
    }

    private static func parts(_ v: String) -> [Int] {
        let core = v.split(separator: "-").first.map(String.init) ?? v
        return core.split(separator: ".").map { Int($0) ?? 0 }
    }
}
