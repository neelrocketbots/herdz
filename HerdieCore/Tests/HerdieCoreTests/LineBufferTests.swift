import Testing
@testable import HerdieCore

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

@Test func manyChunksOfOneLongLine() {
    var b = LineBuffer()
    let chunk = [UInt8](repeating: 0x61, count: 1024)
    for _ in 0..<1023 { #expect(b.append(chunk).isEmpty) }
    #expect(b.append(chunk + Array("\nnext\ntail".utf8)).map(\.count) == [1024 * 1024, 4])
    #expect(b.append(Array("\n".utf8)) == ["tail"])
}

/// Each chunk scans only its new bytes: a long line arriving in small chunks stays linear. It was quadratic,
/// rescanning the whole partial line per chunk (over a minute for this in a debug build).
@Test(.timeLimit(.minutes(1))) func longLineInSmallChunksIsLinear() {
    var b = LineBuffer()
    let chunk = [UInt8](repeating: 0x61, count: 1024)
    for i in 1...4096 {                                     // 4 MB with no newline
        _ = b.append(chunk)
        #expect(b.scanned == i * 1024)                      // the next chunk's scan starts after this one
    }
    #expect(b.append([0x0A]).first?.count == 4096 * 1024)
    #expect(b.scanned == 0)
}

@Test func manyLinesInOneChunk() {
    var b = LineBuffer()
    let lines = (0..<20_000).map { "line \($0)" }
    #expect(b.append(Array((lines.joined(separator: "\n") + "\n").utf8)) == lines)
}
