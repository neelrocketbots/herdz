import Testing
@testable import HerdieCore

private func numbered(_ n: Int) -> String { (1...n).map { "line \($0)\n" }.joined() }

@Test func opensFirstPageThenLoadsMore() async throws {
    let src = MemorySource()
    src.set("/r/big.txt", numbered(4_500))
    let loader = FileTextLoader(source: src, path: "/r/big.txt")
    let first = try await loader.open()
    #expect(first.firstLine == 1)
    #expect(first.lines.count == 2_000)
    #expect(first.lines[0] == "line 1")
    #expect(first.totalLines == 4_500)
    #expect(first.hasMore && !first.hasEarlier)
    let second = try await loader.loadMore()
    #expect(second.lines.count == 4_000)
    let third = try await loader.loadMore()
    #expect(third.lines.count == 4_500)
    #expect(third.lines.last == "line 4500")
    #expect(!third.hasMore)
}

@Test func opensAroundAFarLineAndLoadsEarlier() async throws {
    let src = MemorySource()
    src.set("/r/big.txt", numbered(5_000))
    let loader = FileTextLoader(source: src, path: "/r/big.txt")
    let w = try await loader.open(at: 3_000)
    #expect(w.firstLine == 2_900)
    #expect(w.contains(line: 3_000))
    #expect(w.hasEarlier)
    let earlier = try await loader.loadEarlier()
    #expect(earlier.firstLine == 900)
    #expect(earlier.lines.first == "line 900")
    #expect(earlier.lines.count == 4_000)
}

@Test func nearLineOpensFirstPage() async throws {
    let src = MemorySource()
    src.set("/r/a.swift", numbered(50))
    let w = try await FileTextLoader(source: src, path: "/r/a.swift").open(at: 12)
    #expect(w.firstLine == 1)
    #expect(w.lines.count == 50)
}

@Test func lineFarPastTheEndOpensTheTop() async throws {
    let src = MemorySource()
    src.set("/r/a.txt", numbered(30))
    let w = try await FileTextLoader(source: src, path: "/r/a.txt").open(at: 9_999)
    #expect(w.firstLine == 1)
    #expect(w.lines.count == 30)
    #expect(!w.contains(line: 9_999))
}

@Test func revealUsesLoadedLinesThenNextPageThenJumps() async throws {
    let src = MemorySource()
    src.set("/r/big.txt", numbered(10_000))
    let loader = FileTextLoader(source: src, path: "/r/big.txt")
    _ = try await loader.open()
    let readsBefore = src.reads.withLock { $0.count }
    _ = try await loader.reveal(line: 1_500)
    #expect(src.reads.withLock { $0.count } == readsBefore)
    let next = try await loader.reveal(line: 2_500)
    #expect(next.firstLine == 1 && next.contains(line: 2_500))
    let far = try await loader.reveal(line: 9_000)
    #expect(far.firstLine == 8_900)
}

@Test func splitsLineEnds() {
    #expect(FileTextLoader.split("") == [])
    #expect(FileTextLoader.split("a\r\nb\r\n") == ["a", "b"])
    #expect(FileTextLoader.split("a\n\nb") == ["a", "", "b"])
}

@Test func oversizedLineShowsAMarkerAndPagingContinues() async throws {
    let src = MemorySource()
    src.maxBytes.withLock { $0 = 100 }
    src.set("/r/min.js", String(repeating: "x", count: 500) + "\nshort\n")
    let loader = FileTextLoader(source: src, path: "/r/min.js")
    let w = try await loader.open()
    #expect(w.lines.count == 1)          // the cut first line, as hc returns it
    let more = try await loader.loadMore()
    #expect(more.lines.last == "short")
}

@Test func missingFileThrowsNotFound() async throws {
    let src = MemorySource()
    await #expect(throws: HCError.self) { try await FileTextLoader(source: src, path: "/nope").open() }
}

@Test func concurrentLoadMoreAppendsEachLineOnce() async throws {
    let src = MemorySource()
    src.set("/r/big.txt", numbered(4_500))
    let loader = FileTextLoader(source: src, path: "/r/big.txt")
    _ = try await loader.open()
    src.delay.withLock { $0 = .milliseconds(5) }
    async let a = loader.loadMore()
    async let b = loader.loadMore()
    _ = try await a
    _ = try await b
    let w = try await loader.loadMore()
    #expect(w.firstLine == 1)
    #expect(w.lines == (1...4_500).map { "line \($0)" })
    #expect(!w.hasMore)
}

@Test func loadMoreRacingOpenAtCannotOverwriteTheNewWindow() async throws {
    let src = MemorySource()
    src.set("/r/big.txt", numbered(10_000))
    let loader = FileTextLoader(source: src, path: "/r/big.txt")
    _ = try await loader.open()
    src.delay.withLock { $0 = .milliseconds(20) }
    let before = src.reads.withLock { $0.count }
    let more = Task { try await loader.loadMore() }
    // Wait until loadMore is inside its read (it holds the lock), then start the jump.
    while src.reads.withLock({ $0.count }) == before { await Task.yield() }
    let jump = Task { try await loader.open(at: 5_000) }
    _ = try await more.value
    let w = try await jump.value
    #expect(w.firstLine == 4_900)
    #expect(await loader.window == w)
}

@Test func shortEarlierPageIsPrependedContiguously() async throws {
    let src = MemorySource()
    src.set("/r/big.txt", numbered(5_000))
    let loader = FileTextLoader(source: src, path: "/r/big.txt")
    _ = try await loader.open(at: 3_000)
    src.maxBytes.withLock { $0 = 1_000 }      // each read now returns about 125 lines
    let earlier = try await loader.loadEarlier()
    #expect(earlier.firstLine == 900)
    #expect(earlier.lines.count == 4_000)
    #expect(earlier.lines == (900...4_899).map { "line \($0)" })
    #expect(src.reads.withLock { $0.count } > 2)
}

@Test func earlierAfterFileShrankFallsBackToTheTop() async throws {
    let src = MemorySource()
    src.set("/r/big.txt", numbered(5_000))
    let loader = FileTextLoader(source: src, path: "/r/big.txt")
    _ = try await loader.open(at: 3_000)
    src.set("/r/big.txt", numbered(500))
    let w = try await loader.loadEarlier()
    #expect(w.firstLine == 1)
    #expect(w.lines.count == 500)
    #expect(w.totalLines == 500)
}

@Test func emptyFileOpensAnEmptyWindow() async throws {
    let src = MemorySource()
    src.set("/r/empty.txt", "")
    let w = try await FileTextLoader(source: src, path: "/r/empty.txt").open()
    #expect(w.firstLine == 1)
    #expect(w.lines.isEmpty)
    #expect(w.totalLines == 0)
    #expect(!w.hasMore && !w.hasEarlier)
}

@Test func crlfFileLoadsWithoutCarriageReturns() async throws {
    let src = MemorySource()
    src.set("/r/win.txt", "line 1\r\nline 2\r\nline 3")
    let w = try await FileTextLoader(source: src, path: "/r/win.txt").open()
    #expect(w.lines == ["line 1", "line 2", "line 3"])
    #expect(w.totalLines == 3)
}

@Test func earlierAfterFileEmptiedFallsBackWithoutHanging() async throws {
    let src = MemorySource()
    src.set("/r/big.txt", numbered(5_000))
    let loader = FileTextLoader(source: src, path: "/r/big.txt")
    _ = try await loader.open(at: 3_000)
    src.set("/r/big.txt", "")
    let w = try await loader.loadEarlier()
    #expect(w.lines.isEmpty)
    #expect(w.totalLines == 0)
}
