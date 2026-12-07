import Testing
@testable import Herdie
@testable import HerdieCore

@Test func contentForMatchedRequest() {
    let call = ToolCall(id: "t", name: "Bash", input: .object(["command": .string("npm run migrate")]), result: nil)
    let c = ApproveContent(pending: call)
    #expect(c.title == "Bash")
    #expect(c.target == "npm run migrate")
    #expect(c.decisions == [.yes, .no])
}

@Test func contentForUnmatchedPrompt() {
    let c = ApproveContent(pending: nil)
    #expect(c.title == "Couldn't read this prompt")
    #expect(c.decisions == [.no])
}

@Test func buttonTitles() {
    #expect(ApproveContent.label(.yes) == "Yes")
    #expect(ApproveContent.label(.no) == "No")
}
