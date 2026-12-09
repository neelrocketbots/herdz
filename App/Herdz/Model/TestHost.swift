import Foundation

/// Whether this process is the host app of a test run. The simulator must never SSH to a real Mac, so the app
/// hosted by tests neither connects nor watches the network on its own (tests drive their own models).
enum TestHost {
    static func isActive(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        xctestLoaded: Bool = NSClassFromString("XCTestCase") != nil
    ) -> Bool {
        environment["XCTestConfigurationFilePath"] != nil || xctestLoaded
    }
}

extension AppModel {
    /// The app's own model. Hosted by tests: no automatic connection, no Keychain key and a connect that refuses,
    /// whatever Mac the simulator's defaults hold.
    static func forApp(
        testHost: Bool = TestHost.isActive(),
        configs: MacConfigStore = MacConfigStore(),
        defaults: UserDefaults = .standard
    ) -> AppModel {
        guard testHost else { return AppModel(configs: configs, defaults: defaults) }
        struct HostedByTests: Error {}
        return AppModel(configs: configs, defaults: defaults, autoConnects: false,
                        keyProvider: { throw HostedByTests() },
                        connect: { _, _, _, _ in throw HostedByTests() })
    }
}
