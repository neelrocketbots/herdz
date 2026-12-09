import Testing
@testable import Herdz

/// The jump-to-latest button, and the Activity entry in More.
@Test func jumpToLatestFollowsTheEndAgain() {
    // The tap puts the chat back to following, so the button goes and the scroll is a programmatic one.
    let jump = ChatScroll.jumpToLatest()
    #expect(!jump.scrolledAway)
    // Its scroll stopped short (rows below measured taller than estimated): when the list goes still, settle
    // re-pins instead of leaving the chat scrolled away with the button back up.
    #expect(ChatScroll.settle(userMoved: false, atBottom: false, scrolledAway: jump.scrolledAway) == .init(scrolledAway: false, repin: true))
    // The user grabbed the list during the jump: theirs to leave.
    #expect(ChatScroll.settle(userMoved: true, atBottom: false, scrolledAway: jump.scrolledAway).scrolledAway)
}

@Test func theDeferredRepinOnlyActsWhenStillShortAndStill() {
    #expect(ChatScroll.repinAfterJump(scrolledAway: false, atBottom: false, isScrolling: false))
    #expect(!ChatScroll.repinAfterJump(scrolledAway: false, atBottom: true, isScrolling: false))
    #expect(!ChatScroll.repinAfterJump(scrolledAway: false, atBottom: false, isScrolling: true))
    #expect(!ChatScroll.repinAfterJump(scrolledAway: true, atBottom: false, isScrolling: false))
}

@Test func activityMenuItemCountsWhatRuns() {
    #expect(ActivityLabels.menuItem(running: 0) == "Activity")
    #expect(ActivityLabels.menuItem(running: 2) == "Activity · 2 running")
}
