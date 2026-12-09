import Testing
import Foundation
@testable import Herdz

@Suite struct DictationGestureTests {
    @Test func holdThenReleaseStopsAndKeepsTheText() {
        var g = DictationGesture()
        #expect(g.touchDown() == .start)
        #expect(g.phase == .holding)
        #expect(g.drag(dx: -10, dy: -5) == .none)
        #expect(g.touchUp(heldFor: 2) == .stop)
        #expect(g.phase == .idle)
    }

    @Test func slideLeftCancels() {
        var g = DictationGesture()
        _ = g.touchDown()
        #expect(g.drag(dx: -45, dy: 0) == .none)
        #expect(g.cancelProgress == 0.5)
        #expect(g.drag(dx: -DictationGesture.cancelDistance, dy: 0) == .cancel)
        #expect(g.phase == .idle)
        // Letting go afterwards does nothing more.
        #expect(g.touchUp(heldFor: 3) == .none)
    }

    @Test func slideUpLocksAndTheNextTapEnds() {
        var g = DictationGesture()
        _ = g.touchDown()
        #expect(g.drag(dx: 0, dy: -DictationGesture.lockDistance) == .lock)
        #expect(g.phase == .locked)
        #expect(g.touchUp(heldFor: 1) == .none)
        #expect(g.phase == .locked)
        // Locked: dragging the next press around changes nothing; its release ends dictation.
        #expect(g.touchDown() == .none)
        #expect(g.drag(dx: -200, dy: 0) == .none)
        #expect(g.touchUp(heldFor: 0.1) == .stop)
        #expect(g.phase == .idle)
    }

    @Test func aQuickTapStartsAndTheNextTapStops() {
        var g = DictationGesture()
        #expect(g.touchDown() == .start)
        #expect(g.touchUp(heldFor: 0.1) == .none)
        #expect(g.phase == .locked)
        #expect(g.touchDown() == .none)
        #expect(g.touchUp(heldFor: 0.1) == .stop)
    }

    @Test func cancelWhileLockedAndToggleForVoiceOver() {
        var g = DictationGesture()
        #expect(g.toggle() == .start)
        #expect(g.phase == .locked)
        #expect(g.cancel() == .cancel)
        #expect(g.cancel() == .none)
        #expect(g.toggle() == .start)
        #expect(g.toggle() == .stop)
    }

    @Test func aSecondTouchDownDuringAPressIsIgnored() {
        var g = DictationGesture()
        #expect(g.touchDown() == .start)
        #expect(g.touchDown() == .none)
        #expect(g.touchUp(heldFor: 1) == .stop)
        #expect(g.touchUp(heldFor: 1) == .none)
    }
}

@Suite struct DictationUndoTests {
    @Test func mergeAddsASpaceOnlyWhenNeeded() {
        #expect(DictationUndo.merge("", " hello ") == "hello")
        #expect(DictationUndo.merge("fix it", "and test") == "fix it and test")
        #expect(DictationUndo.merge("fix it ", "and test") == "fix it and test")
        #expect(DictationUndo.merge("line\n", "next") == "line\nnext")
        #expect(DictationUndo.merge("keep", "  ") == "keep")
    }

    @Test func undoOnlyWhileTheDraftIsUnchanged() {
        let u = DictationUndo(before: "fix", after: "fix it now", duration: 9)
        #expect(u.canUndo(current: "fix it now"))
        #expect(!u.canUndo(current: "fix it now!"))
        #expect(!DictationUndo(before: "a", after: "a", duration: 1).canUndo(current: "a"))
    }

    @Test func clock() {
        #expect(DictationUndo.clock(9.7) == "0:09")
        #expect(DictationUndo.clock(75) == "1:15")
        #expect(DictationUndo.clock(-1) == "0:00")
    }

    @Test func levelsSpanFiftyDecibels() {
        #expect(Dictation.normalized(rms: 0) == 0)
        #expect(Dictation.normalized(rms: 1) == 1)
        #expect(abs(Dictation.normalized(rms: 0.0031623) - 0) < 0.01)     // -50 dB
        #expect(abs(Dictation.normalized(rms: 0.0562341) - 0.5) < 0.01)   // -25 dB
    }
}

@Suite struct DictationSendTests {
    @Test func aStopSendsWhenTheSettingIsOn() {
        #expect(DictationSend.shouldSend(enabled: true, effect: .stop, spoken: "run the tests", isOnline: true, isBlocked: false))
        // Off (the default): the text only goes into the draft.
        #expect(!DictationSend.shouldSend(enabled: false, effect: .stop, spoken: "run the tests", isOnline: true, isBlocked: false))
    }

    @Test func aLockedDictationEndedByTapSends() {
        var g = DictationGesture()
        _ = g.touchDown()
        _ = g.drag(dx: 0, dy: -DictationGesture.lockDistance)
        _ = g.touchUp(heldFor: 1)
        _ = g.touchDown()
        let effect = g.touchUp(heldFor: 0.1)
        #expect(DictationSend.shouldSend(enabled: true, effect: effect, spoken: "yes", isOnline: true, isBlocked: false))
    }

    @Test func cancelNeverSends() {
        var g = DictationGesture()
        _ = g.touchDown()
        let effect = g.drag(dx: -DictationGesture.cancelDistance, dy: 0)
        #expect(effect == .cancel)
        #expect(!DictationSend.shouldSend(enabled: true, effect: effect, spoken: "never mind", isOnline: true, isBlocked: false))
        // A release after the slide is no stop either.
        #expect(!DictationSend.shouldSend(enabled: true, effect: g.touchUp(heldFor: 2), spoken: "never mind", isOnline: true, isBlocked: false))
        // Nor the Cancel button while locked.
        #expect(!DictationSend.shouldSend(enabled: true, effect: .cancel, spoken: "never mind", isOnline: true, isBlocked: false))
    }

    @Test func blockedOfflineOrSilentKeepsTheDraft() {
        #expect(!DictationSend.shouldSend(enabled: true, effect: .stop, spoken: "yes", isOnline: false, isBlocked: false))
        #expect(!DictationSend.shouldSend(enabled: true, effect: .stop, spoken: "yes", isOnline: true, isBlocked: true))
        #expect(!DictationSend.shouldSend(enabled: true, effect: .stop, spoken: "  \n", isOnline: true, isBlocked: false))
    }
}
