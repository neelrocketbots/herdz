import Testing
@testable import HerdieCore

struct NewSpaceFolderTests {
    @Test func suggestsTheParentOfTheFirstSpace() throws {
        let spaces = try HerdrLayout(doc: Fixture.json("herdr-app-doc.json")).spaces   // first: /Users/neel/Dev/acme-web
        #expect(NewSpaceFolder.suggestion(for: spaces) == "/Users/neel/Dev/")
        #expect(NewSpaceFolder.suggestion(for: []) == "/Users/")
    }

    @Test func normalizesWhitespaceAndTrailingSlashes() {
        #expect(NewSpaceFolder.normalized("  /Users/me/Dev/app/ \n") == "/Users/me/Dev/app")
        #expect(NewSpaceFolder.normalized("/") == "/")
    }

    @Test func explainsUnusableInput() {
        #expect(NewSpaceFolder.problem("  ") == "Enter a folder.")
        #expect(NewSpaceFolder.problem("~/Dev/app") == "Enter the full path, starting with /.")
        #expect(NewSpaceFolder.problem("Dev/app") == "Enter the full path, starting with /.")
        #expect(NewSpaceFolder.problem("/Users/me/Dev/app/") == nil)
    }
}
