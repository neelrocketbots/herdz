#if DEBUG
import Foundation
import HerdieSSH

/// DEBUG launch arguments that let a script drive the app in the Simulator without taps.
///  -herdieDebugPrintKey <path>                 writes this iPhone's public key (authorized_keys line) to <path>
///  -herdieDebugConnect <host> <port> <user>    saves that Mac as current, trusts its host key on first use, connects
///  -herdieDebugOpenChat <terminalID>           once connected, pushes that terminal's chat
enum DebugLaunch {
    private static func values(after flag: String, count: Int) -> [String]? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: flag), i + count < args.count else { return nil }
        return Array(args[(i + 1)...(i + count)])
    }

    @MainActor
    static func run(_ model: AppModel) async {
        if let path = values(after: "-herdieDebugPrintKey", count: 1)?.first {
            do {
                let line = try model.ensureKey().openSSHPublicKey
                try (line + "\n").write(toFile: path, atomically: true, encoding: .utf8)
            } catch {
                print("herdieDebug: could not write key: \(error)")
            }
        }
        if let c = values(after: "-herdieDebugConnect", count: 3), let port = Int(c[1]) {
            await connect(model, target: SSHTarget(host: c[0], port: port, username: c[2]))
        }
        if let id = values(after: "-herdieDebugOpenChat", count: 1)?.first {
            for _ in 0..<300 where !(model.connectionState?.isOnline ?? false) {
                try? await Task.sleep(for: .milliseconds(100))
            }
            try? await Task.sleep(for: .milliseconds(500))   // RootView is up and watching for requests
            model.push(.chat(id))
        }
    }

    /// What Add Mac does: save the Mac, connect once so its host key is pinned on first use, then go on to the app.
    @MainActor
    private static func connect(_ model: AppModel, target: SSHTarget) async {
        guard !model.isOnboarded || model.configs.current?.target != target else {
            model.finishOnboarding()
            return
        }
        let mac = model.macConfig(for: target)
        do {
            let opener = try await model.opener(for: mac)()
            await opener.shutdown()
        } catch {
            print("herdieDebug: connect to \(target.host) failed: \(error)")
        }
        // Saved as is, even if refused: scripts use this to look at failure states in the app.
        model.markVerified(mac.id)
        model.finishOnboarding()
    }
}
#endif
