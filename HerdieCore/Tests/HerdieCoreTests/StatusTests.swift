import Testing
@testable import HerdieCore

@Test func latestUsageSkipsSyntheticAndOtherRecords() throws {
    let text = try Fixture.text("status-usage.jsonl")
    let usage = try #require(ModelUsage.latest(in: text))
    #expect(usage == ModelUsage(model: "claude-opus-5-5", contextTokens: 2 + 300 + 151_698))
}

@Test func usageNeedsAModelAndTokens() {
    #expect(ModelUsage.parse(line: #"{"type":"user","message":{"usage":{"input_tokens":5}}}"#) == nil)
    #expect(ModelUsage.parse(line: #"{"type":"assistant","message":{"content":[]}}"#) == nil)
    #expect(ModelUsage.parse(line: #"{"type":"assistant","message":{"model":"claude-haiku-4-5","usage":{}}}"#) == nil)
    #expect(ModelUsage.parse(line: #"{"type":"assistant","message":{"model":"claude-haiku-4-5","usage":{"input_tokens":7}}}"#)
            == ModelUsage(model: "claude-haiku-4-5", contextTokens: 7))
    #expect(ModelUsage.parse(line: "not json \"usage\"") == nil)
    #expect(ModelUsage.latest(in: "") == nil)
}

@Test func halfWrittenLastLineIsIgnored() throws {
    let text = try Fixture.text("status-usage.jsonl")
    let cut = text + #"{"type":"assistant","message":{"model":"claude-opus-5-5","usage":{"input_tokens":9"#
    #expect(ModelUsage.latest(in: cut)?.contextTokens == 152_000)
}

@Test func contextWindowsByModel() {
    #expect(ModelContext.window(for: "claude-opus-5-5") == 1_000_000)
    #expect(ModelContext.window(for: "claude-sonnet-5-5") == 1_000_000)
    #expect(ModelContext.window(for: "claude-haiku-5-5") == 1_000_000)
    #expect(ModelContext.window(for: "claude-fable-5-1") == 1_000_000)
    #expect(ModelContext.window(for: "claude-opus-4-8") == 1_000_000)
    #expect(ModelContext.window(for: "claude-haiku-4-5") == 200_000)
    #expect(ModelContext.window(for: "claude-sonnet-4-5-20250929") == 200_000)
    #expect(ModelContext.window(for: "claude-sonnet-4-5-20250929[1m]") == 1_000_000)
    #expect(ModelContext.window(for: "claude-sonnet-4-5", used: 250_000) == 1_000_000)   // more than 200K used: it must be 1M
    #expect(ModelContext.window(for: "some-future-model") == 200_000)
}

@Test func modelDisplayNames() {
    #expect(ModelContext.displayName("claude-opus-5-5") == "Opus 5.5")
    #expect(ModelContext.displayName("claude-sonnet-4-5-20250929") == "Sonnet 4.5")
    #expect(ModelContext.displayName("claude-fable-5") == "Fable 5")
    #expect(ModelContext.displayName("claude-haiku-4-5[1m]") == "Haiku 4.5")
    #expect(ModelContext.displayName("gpt-oss") == "gpt-oss")
    #expect(ModelContext.displayName("claude-opus") == "claude-opus")
}

@Test func meterPercentAndShortCounts() {
    let m = ContextMeter(ModelUsage(model: "claude-haiku-4-5", contextTokens: 150_000))
    #expect(m.percent == 75)
    #expect(m.modelName == "Haiku 4.5")
    #expect(ContextMeter(ModelUsage(model: "claude-opus-5-5", contextTokens: 152_000)).percent == 15)
    #expect(ContextMeter(ModelUsage(model: "claude-haiku-4-5", contextTokens: 199_999)).percent == 100)     // rounded, like the statusline
    #expect(ContextMeter.short(950) == "950")
    #expect(ContextMeter.short(152_000) == "152K")
    #expect(ContextMeter.short(1_000_000) == "1M")
    #expect(ContextMeter.short(1_250_000) == "1.2M")
}

@Test func configWindowsOverrideTheTable() throws {
    // Claude Code's per-account windows, cached in the config's `.claude.json` (Opus 5.5 at 400K on a subscription).
    let json = #"{"cachedGrowthBookFeatures":{"tengu_glimmering_blanket":{"windows":{"claude-opus-5-5":400000},"hostPercent":92}}}"#
    let windows = ModelContext.windows(configJSON: json)
    #expect(windows == ["claude-opus-5-5": 400_000])
    #expect(ModelContext.window(for: "claude-opus-5-5", windows: windows) == 400_000)
    #expect(ModelContext.window(for: "claude-opus-5-5[1m]", windows: windows) == 1_000_000)
    #expect(ModelContext.window(for: "claude-sonnet-5-5", windows: windows) == 1_000_000)     // not listed: the table
    #expect(ModelContext.window(for: "claude-opus-5-5", used: 450_000, windows: windows) == 1_000_000)
    // The older key, and junk.
    #expect(ModelContext.windows(configJSON: #"{"cachedFeatureFlags":{"tengu_glimmering_blanket":{"windows":{"claude-opus-5":400000}}}}"#) == ["claude-opus-5": 400_000])
    #expect(ModelContext.windows(configJSON: "{}").isEmpty)
    #expect(ModelContext.windows(configJSON: "not json").isEmpty)
    #expect(ModelContext.configFile(configDir: "/Users/n/.claude", home: "/Users/n") == "/Users/n/.claude.json")
    #expect(ModelContext.configFile(configDir: "/Users/n/.claude2", home: "/Users/n") == "/Users/n/.claude2/.claude.json")
}

@Test func meterMatchesClaudeCodesStatusLine() {
    // The statusline's `used_percentage`: input tokens over the window, rounded (28 138 of 1M shows 3%).
    #expect(ContextMeter(ModelUsage(model: "claude-opus-5-5", contextTokens: 28_138)).percent == 3)
    let m = ContextMeter(ModelUsage(model: "claude-opus-5-5", contextTokens: 79_000), windows: ["claude-opus-5-5": 400_000])
    #expect(m.percent == 20)
    #expect(m.windowTokens == 400_000)
}
