import Testing
@testable import HerdieSSH
@testable import HerdieCore

let keyA = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl"
let keyB = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHo2VZbXz0fjCgr3hMrO5rI9kfM7Hcf9GQ4m1bUQWqQ7"

@Test func fingerprintFormat() {
    let fp = HostKeyFingerprint.sha256(openSSH: keyA)
    #expect(fp.hasPrefix("SHA256:"))
    #expect(!fp.hasSuffix("="))
    #expect(fp.count == 50)   // "SHA256:" + 43 base64 chars
}

@Test func firstConnectAccepts() {
    #expect((try? HostKeyDecision.evaluate(pinned: nil, seen: keyA).get()) != nil)
}

@Test func samePinnedKeyAccepts() {
    #expect((try? HostKeyDecision.evaluate(pinned: keyA, seen: keyA).get()) != nil)
}

// Review Focus 5: changed host key → hard stop with both fingerprints.
@Test func changedKeyIsHardStop() {
    let result = HostKeyDecision.evaluate(pinned: keyA, seen: keyB)
    guard case .failure(let error) = result else { Issue.record("accepted a changed key"); return }
    #expect(error == .hostKeyChanged(expected: HostKeyFingerprint.sha256(openSSH: keyA), received: HostKeyFingerprint.sha256(openSSH: keyB)))
    #expect(error.isFatal)
}

@Test func repinTakesOnlyTheKeyWhoseFingerprintWasShown() {
    let shown = HostKeyFingerprint.sha256(openSSH: keyB)
    #expect(HostKeyRepin.key(seen: keyB, confirmedFingerprint: shown) == keyB)
    #expect(HostKeyRepin.key(seen: keyA, confirmedFingerprint: shown) == nil)   // a different key since
    #expect(HostKeyRepin.key(seen: nil, confirmedFingerprint: shown) == nil)
}
