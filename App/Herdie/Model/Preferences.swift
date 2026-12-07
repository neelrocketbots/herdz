import Foundation
import Observation
import UIKit
import HerdieCore

/// Settings › Appearance. Applied to the window (`overrideUserInterfaceStyle`), so sheets follow too.
enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
    var symbol: String {
        switch self {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max"
        case .dark: "moon"
        }
    }
    var uiStyle: UIUserInterfaceStyle {
        switch self {
        case .system: .unspecified
        case .light: .light
        case .dark: .dark
        }
    }
}

/// Everything Settings changes, in UserDefaults. The one place the app keeps preferences.
@MainActor @Observable
final class Preferences {
    enum Key {
        static let appearance = "herdie.appearance"
        static let terminalTheme = "herdie.terminalTheme"
        static let terminalFont = "herdie.terminalFont"
        static let terminalFontSize = "herdie.terminalFontSize"
        static let keyBar = "herdie.keyBar"
        static let haptics = "herdie.haptics"
        static let autoOpenApprove = "herdie.autoOpenApprove"
        static let showThinking = "herdie.showThinking"
        static let chatKeyRow = "herdie.chatKeyRow"
    }

    static let fontSizes: ClosedRange<Double> = 9...20
    static let defaultFontSize: Double = 12

    @ObservationIgnored private let defaults: UserDefaults

    /// Dark by default: today's look, unchanged on update.
    var appearance: Appearance { didSet { defaults.set(appearance.rawValue, forKey: Key.appearance) } }
    var terminalThemeID: String { didSet { defaults.set(terminalThemeID, forKey: Key.terminalTheme) } }
    /// A monospaced font family on this device; "" is the system's (SF Mono).
    var terminalFont: String { didSet { defaults.set(terminalFont, forKey: Key.terminalFont) } }
    var terminalFontSize: Double {
        didSet {
            let clamped = min(max(terminalFontSize, Self.fontSizes.lowerBound), Self.fontSizes.upperBound)
            if clamped != terminalFontSize { terminalFontSize = clamped; return }
            defaults.set(terminalFontSize, forKey: Key.terminalFontSize)
        }
    }
    var keyBar: [KeyBarItem] { didSet { defaults.set(KeyBarLayout.encode(keyBar), forKey: Key.keyBar) } }
    var haptics: Bool { didSet { defaults.set(haptics, forKey: Key.haptics) } }
    /// Off: a block never pops the Approve sheet by itself (the bar and the haptic still say it).
    var autoOpenApprove: Bool { didSet { defaults.set(autoOpenApprove, forKey: Key.autoOpenApprove) } }
    var showThinking: Bool { didSet { defaults.set(showThinking, forKey: Key.showThinking) } }
    /// The chat's key row; hidden until the keyboard button shows it.
    var chatKeyRowShown: Bool { didSet { defaults.set(chatKeyRowShown, forKey: Key.chatKeyRow) } }

    var terminalTheme: TerminalTheme { TerminalTheme.named(terminalThemeID) }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func flag(_ key: String, _ fallback: Bool) -> Bool { defaults.object(forKey: key) == nil ? fallback : defaults.bool(forKey: key) }
        appearance = defaults.string(forKey: Key.appearance).flatMap(Appearance.init(rawValue:)) ?? .dark
        terminalThemeID = defaults.string(forKey: Key.terminalTheme) ?? TerminalTheme.herdie.id
        terminalFont = defaults.string(forKey: Key.terminalFont) ?? ""
        let size = defaults.double(forKey: Key.terminalFontSize)
        terminalFontSize = size == 0 ? Self.defaultFontSize : min(max(size, Self.fontSizes.lowerBound), Self.fontSizes.upperBound)
        keyBar = KeyBarLayout.decode(defaults.stringArray(forKey: Key.keyBar))
        haptics = flag(Key.haptics, true)
        autoOpenApprove = flag(Key.autoOpenApprove, true)
        showThinking = flag(Key.showThinking, true)
        chatKeyRowShown = flag(Key.chatKeyRow, false)
    }
}
