import UIKit

/// Settings › Appearance, on every window of the app, so sheets and alerts follow.
/// (`preferredColorScheme(nil)` doesn't reliably undo an earlier dark or light in presented sheets.)
@MainActor
enum AppearanceApplier {
    static func apply(_ appearance: Appearance) {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        apply(appearance, to: windows)
    }

    static func apply(_ appearance: Appearance, to windows: [UIWindow]) {
        for window in windows where window.overrideUserInterfaceStyle != appearance.uiStyle {
            window.overrideUserInterfaceStyle = appearance.uiStyle
        }
    }
}
