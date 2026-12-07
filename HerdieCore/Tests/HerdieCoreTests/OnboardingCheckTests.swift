import Testing
@testable import HerdieCore

@Test func failureMarksItsStepAndTheOnesBefore() {
    let states = CheckStep.allCases.map {
        OnboardingCheck.state(of: $0, finished: false, running: false, failure: .hcTooOld("0.1.2"), hostPinned: true)
    }
    #expect(states == [.done, .failed, .pending, .pending])
    #expect(OnboardingCheck.state(of: .ssh, finished: false, running: false, failure: .authRefused, hostPinned: true) == .failed)
    #expect(OnboardingCheck.failedStep(for: .other("Mac didn't answer in time.")) == .connected)
}

@Test func runningAndFinishedStates() {
    #expect(CheckStep.allCases.allSatisfy { OnboardingCheck.state(of: $0, finished: true, running: false, failure: nil, hostPinned: true) == .done })
    #expect(OnboardingCheck.state(of: .herdr, finished: false, running: true, failure: nil, hostPinned: false) == .checking)
    #expect(OnboardingCheck.state(of: .sessions, finished: false, running: false, failure: nil, hostPinned: false) == .pending)
    #expect(CheckState.failed.spoken == "Failed")
}
