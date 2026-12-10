import Testing
@testable import HerdzCore

@Test func appendedLinesReplaceTheLastShownOne() {
    let shown = OutputTail(lines: 3, text: "a\nb\nc")                 // "c" was still being written
    #expect(shown.resumeLine(count: 5) == 3)
    let next = shown.merged(chunk: "c done\nd\ne\n", count: 5, keep: 200)
    #expect(next == OutputTail(lines: 5, text: "a\nb\nc done\nd\ne\n"))
}

@Test func aGrowingProgressLineIsUpdatedInPlace() {
    let shown = OutputTail(lines: 2, text: "start\n10%")
    let next = shown.merged(chunk: "10%\r40%", count: 2, keep: 200)
    #expect(next.text == "start\n10%\r40%")
}

@Test func onlyTheNewestLinesAreKept() {
    let shown = OutputTail(lines: 3, text: "1\n2\n3\n")
    #expect(shown.merged(chunk: "3\n4\n5\n", count: 5, keep: 3).text == "3\n4\n5\n")
}

@Test func aShrunkOrEmptyFileIsReadAfresh() {
    #expect(OutputTail(lines: 0, text: "").resumeLine(count: 4) == nil)
    #expect(OutputTail(lines: 9, text: "x\n").resumeLine(count: 4) == nil)
}
