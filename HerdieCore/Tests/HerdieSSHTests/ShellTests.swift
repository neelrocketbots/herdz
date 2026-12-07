import Foundation
import HerdieCore
import Testing
@testable import HerdieSSH

@Test func singleQuoteEscaping() {
    #expect(ShellQuote.single("plain") == "'plain'")
    #expect(ShellQuote.single("it's") == #"'it'\''s'"#)
    // Backslashes go outside the quotes too: fish treats \\ and \' inside single quotes as escapes.
    #expect(ShellQuote.single(#"a\b"#) == #"'a'\\'b'"#)
}

/// Round trip: the quoted word reaches the program as exactly the original string.
@Test(arguments: ["/bin/sh", "/bin/zsh", "/bin/bash", "/bin/dash"])
func singleQuotedWordSurvivesTheShell(outer: String) throws {
    let nasty = #"it's a "test" with $HOME, `backticks`, \\ and \' and ; | & * ~"#
    let result = try run(outer, ["-c", "printf %s " + ShellQuote.single(nasty)], env: ["PATH": "/usr/bin:/bin"])
    #expect(result.status == 0)
    #expect(result.output == nasty)
}

@Test func hcCommandRunsThePOSIXScriptUnderBinSh() {
    #expect(SSHHCOpener.hcCommand == "/bin/sh -c " + ShellQuote.single(SSHHCOpener.hcScript))
}

/// No hc in the login PATH and none in ~/.local/bin → exit 127 → "Herdr not found on Mac."
@Test(arguments: ["/bin/sh", "/bin/zsh", "/bin/bash"])
func hcCommandWithoutHcExits127(outer: String) throws {
    try withHome { home in
        let result = try run(outer, ["-c", SSHHCOpener.hcCommand], env: ["HOME": home.path, "SHELL": "/bin/sh", "PATH": "/usr/bin:/bin"])
        #expect(result.status == 127)
    }
}

/// Falls back to ~/.local/bin/hc when the login shell can't find hc.
@Test(arguments: ["/bin/sh", "/bin/zsh", "/bin/bash"])
func hcCommandFallsBackToLocalBin(outer: String) throws {
    try withHome { home in
        let bin = home.appendingPathComponent(".local/bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try fakeHc(at: bin.appendingPathComponent("hc"), says: "local")
        let result = try run(outer, ["-c", SSHHCOpener.hcCommand], env: ["HOME": home.path, "SHELL": "/bin/sh", "PATH": "/usr/bin:/bin"])
        #expect(result.status == 0)
        #expect(result.output == "local connect\n")
    }
}

/// Prefers the hc the login shell finds on its PATH.
@Test func hcCommandUsesLoginShellPath() throws {
    try withHome { home in
        let bin = home.appendingPathComponent("tools")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try fakeHc(at: bin.appendingPathComponent("hc"), says: "login")
        // bash -l reads ~/.bash_profile, which puts the tools dir on PATH (as a user's profile would).
        try Data(#"export PATH="$HOME/tools:$PATH""#.utf8).write(to: home.appendingPathComponent(".bash_profile"))
        let result = try run("/bin/sh", ["-c", SSHHCOpener.hcCommand], env: ["HOME": home.path, "SHELL": "/bin/bash", "PATH": "/usr/bin:/bin"])
        #expect(result.status == 0)
        #expect(result.output == "login connect\n")
    }
}

private func fakeHc(at url: URL, says word: String) throws {
    try Data("#!/bin/sh\necho \(word) \"$@\"\n".utf8).write(to: url)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
}

private func withHome(_ body: (URL) throws -> Void) throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("herdie-shell-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: home) }
    try body(home)
}

private func run(_ shell: String, _ args: [String], env: [String: String]) throws -> (status: Int32, output: String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: shell)
    p.arguments = args
    p.environment = env
    let out = Pipe()
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    try p.run()
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus, String(decoding: data, as: UTF8.self))
}
