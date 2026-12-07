import Testing
@testable import HerdieSSH

@Test func tailscaleHostsAreRecognised() {
    for host in ["100.64.0.1", "100.101.102.103", "100.127.255.254", "fd7a:115c:a1e0::1", "FD7A:115C:A1E0:AB12::5",
                 "my-macbook-pro.tail1234.ts.net", "Mac.Tail-ABC.TS.NET.", "my-macbook-pro"] {
        #expect(TailscaleHost.isTailscale(host), "\(host)")
    }
}

@Test func otherHostsGetTheHint() {
    for host in ["192.168.1.20", "10.0.0.5", "100.63.255.255", "100.128.0.1", "fd7a:115c:a1e1::1", "fe80::1",
                 "my-macbook-pro.local", "mac.example.com", "ts.net.example.com"] {
        #expect(!TailscaleHost.isTailscale(host), "\(host)")
    }
}

@Test func verifyCommandMatchesKeyType() {
    #expect(HostKeyFingerprint.verifyCommand(openSSH: "ssh-ed25519 AAAA") == "ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub")
    #expect(HostKeyFingerprint.verifyCommand(openSSH: "ecdsa-sha2-nistp256 AAAA") == "ssh-keygen -lf /etc/ssh/ssh_host_ecdsa_key.pub")
    #expect(HostKeyFingerprint.verifyCommand(openSSH: "ssh-rsa AAAA") == "ssh-keygen -lf /etc/ssh/ssh_host_rsa_key.pub")
}

@Test func failedInstallHasReadableMessageAndDetails() {
    let error = KeyInstallError.commandFailed(exitCode: 1, output: "chmod: ~/.ssh: Operation not permitted\n")
    #expect(error.message == "Couldn't add the key on your Mac.")
    #expect(error.details == "Exit code 1\nchmod: ~/.ssh: Operation not permitted")
}
