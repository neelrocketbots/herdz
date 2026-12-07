import Testing
@testable import HerdleCore

@Test func splitsCompleteLinesAndKeepsRemainder() {
    var b = LineBuffer()
    #expect(b.append(Array("{\"a\":1}\n{\"b\"".utf8)) == ["{\"a\":1}"])
    #expect(b.append(Array(":2}\n".utf8)) == ["{\"b\":2}"])
}

@Test func handlesMultibyteSplitAcrossChunks() {
    var b = LineBuffer()
    let bytes = Array("\"é\"\n".utf8)          // é is two bytes
    #expect(b.append(bytes[0..<2]) == [])
    #expect(b.append(bytes[2...]) == ["\"é\""])
}

@Test func dropsCarriageReturnAndEmptyLines() {
    var b = LineBuffer()
    #expect(b.append(Array("a\r\n\n b\n".utf8)) == ["a", " b"])
}
