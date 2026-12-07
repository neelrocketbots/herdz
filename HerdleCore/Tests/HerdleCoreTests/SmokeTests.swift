import Testing
@testable import HerdleCore

@Test func minimumVersionIsSet() {
    #expect(HerdleCore.minimumHCVersion == "0.1.23")
}
