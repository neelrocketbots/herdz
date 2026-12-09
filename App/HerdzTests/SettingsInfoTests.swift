import Testing
import HerdzCore
import HerdzSSH
@testable import Herdz

@Test func settingsStrings() {
    #expect(SettingsInfo.version("0.1.23") == "hc 0.1.23")
    #expect(SettingsInfo.version(nil) == "—")
    #expect(SettingsInfo.text("mac") == "mac")
    #expect(SettingsInfo.text(nil) == "—")
}

@Test func emptySpacesKind() {
    #expect(SpacesEmpty.kind(for: .connected) == .none)
    #expect(SpacesEmpty.kind(for: .connecting) == .connecting)
    #expect(SpacesEmpty.kind(for: nil) == .connecting)
    #expect(SpacesEmpty.kind(for: .reconnecting(attempt: 1, lastError: nil)) == .offline)
    #expect(SpacesEmpty.kind(for: .failed(.authRefused)) == .offline)
}

@Test func appVersionReadsBundleInfo() {
    #expect(SettingsInfo.appVersion(["CFBundleShortVersionString": "1.2", "CFBundleVersion": "34"]) == "1.2 (34)")
    #expect(SettingsInfo.appVersion(["CFBundleShortVersionString": "1.2"]) == "1.2")
    #expect(SettingsInfo.appVersion(nil) == "—")
}

@Test func addressShowsThePortOnlyWhenNot22() {
    #expect(SettingsInfo.address(SSHTarget(host: "mac", username: "neel")) == "neel@mac")
    #expect(SettingsInfo.address(SSHTarget(host: "mac", port: 2222, username: "neel")) == "neel@mac:2222")
}

@Test func approveSheetStaysShutWhenAutoOpenIsOff() {
    #expect(ApproveHandoff.decide(blocked: true, previewOpen: false, autoOpen: false) == .stay)
    #expect(ApproveHandoff.decide(blocked: true, previewOpen: true, autoOpen: false) == .stay)
    #expect(ApproveHandoff.decide(blocked: false, previewOpen: false, autoOpen: false) == .dismiss)
    #expect(ApproveHandoff.decide(blocked: true, previewOpen: false) == .present)
}

@Test func thinkingRowsCanBeHidden() {
    let items: [ChatItem] = [.user(id: "u", text: "hi", imageCount: 0), .thinking(id: "t", text: "hmm"), .assistant(id: "a", text: "ok")]
    #expect(ChatRowFilter.visible(items, showThinking: true) == items)
    #expect(ChatRowFilter.visible(items, showThinking: false).map(\.id) == ["u", "a"])
}

@Test func toolRowsCanBeHiddenButNotThoseAboutYou() {
    func tool(_ id: String, _ name: String, result: ToolResult? = nil) -> ChatItem {
        .tool(ToolCall(id: id, name: name, input: .object([:]), result: result))
    }
    let denied = ToolResult(text: "The user doesn't want to proceed with this tool use.", isError: true)
    let items: [ChatItem] = [
        .user(id: "u", text: "hi", imageCount: 0),
        tool("read", "Read"), tool("bash", "Bash", result: ToolResult(text: "ok", isError: false)),
        tool("ask", "AskUserQuestion"), tool("plan", "ExitPlanMode"), tool("agent", "Task"),
        tool("no", "Edit", result: denied), tool("waiting", "Bash"),
        .assistant(id: "a", text: "done"),
    ]
    #expect(ChatRowFilter.visible(items, showThinking: true, showTools: true) == items)
    #expect(ChatRowFilter.visible(items, showThinking: true, showTools: false, keepToolID: "waiting").map(\.id)
            == ["u", "ask", "plan", "agent", "no", "waiting", "a"])
    #expect(ChatRowFilter.visible(items, showThinking: true, showTools: false).map(\.id) == ["u", "ask", "plan", "agent", "no", "a"])
}
