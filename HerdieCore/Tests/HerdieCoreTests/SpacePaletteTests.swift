import Testing
@testable import HerdieCore

struct SpacePaletteTests {
    @Test func fnv1aMatchesReferenceVectors() {
        #expect(SpacePalette.fnv1a("") == 0x811C_9DC5)
        #expect(SpacePalette.fnv1a("a") == 0xE40C_292C)
        #expect(SpacePalette.fnv1a("spae80a80b187091f89e82a46d84c31a27") == 0x2090_3A85)
    }

    @Test func indexIsStableForRealSpaceIDs() {
        #expect(SpacePalette.index(for: "spae80a80b187091f89e82a46d84c31a27") == 5)
        #expect(SpacePalette.index(for: "spac3a5675f0941cf903a33fbae7648ae6") == 0)
        #expect(SpacePalette.index(for: "sp3d02489ac5f01bfbe40ecd821cc1990c") == 4)
        #expect(SpacePalette.index(for: "") == 5)
    }

    @Test func paletteHasEightDistinctColours() {
        #expect(SpacePalette.colors.count == 8)
        #expect(Set(SpacePalette.colors).count == 8)
        #expect(SpacePalette.color(for: "spac3a5675f0941cf903a33fbae7648ae6") == SpacePalette.colors[0])
    }

    @Test func keysSpreadOverThePalette() {
        let indices = (0..<200).map { SpacePalette.index(for: "sp\($0)") }
        #expect(indices.allSatisfy { (0..<8).contains($0) })
        #expect(Set(indices).count == 8)
    }
}
