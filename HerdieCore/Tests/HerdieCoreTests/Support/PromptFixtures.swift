import Foundation
@testable import HerdieCore

/// A spike screen, parsed: `prompt-<name>.txt` in Fixtures (`prompt-v339-*` are claude 2.1.339 screens, plan 5 spike).
func promptScreen(_ name: String) throws -> PromptScreen {
    PromptScreen.parse(try Fixture.text("prompt-\(name).txt"))
}
