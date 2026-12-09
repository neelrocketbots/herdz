import Testing
import Foundation
import UIKit
@testable import Herdz
@testable import HerdzCore

@MainActor private func freshDefaults() throws -> UserDefaults {
    try #require(UserDefaults(suiteName: "herdz-prefs-\(UUID())"))
}

@MainActor @Test func preferencesDefaults() throws {
    let p = Preferences(defaults: try freshDefaults())
    #expect(p.appearance == .dark)
    #expect(p.terminalThemeID == TerminalTheme.herdz.id)
    #expect(p.terminalTheme == .herdz)
    #expect(p.terminalFont == "")
    #expect(p.terminalFontSize == Preferences.defaultFontSize)
    #expect(p.keyBar == KeyBarLayout.standard)
    #expect(p.haptics && p.autoOpenApprove && p.showThinking && p.showTools)
    #expect(!p.chatKeyRowShown)
    #expect(!p.sendAfterDictation)
}

@MainActor @Test func preferencesPersist() throws {
    let d = try freshDefaults()
    let p = Preferences(defaults: d)
    p.appearance = .light
    p.terminalThemeID = TerminalTheme.dracula.id
    p.terminalFont = "Menlo"
    p.terminalFontSize = 15
    p.keyBar = [.key(.esc), .ctrl]
    p.haptics = false
    p.autoOpenApprove = false
    p.showThinking = false
    p.showTools = false
    p.chatKeyRowShown = true
    p.sendAfterDictation = true
    let q = Preferences(defaults: d)
    #expect(q.appearance == .light)
    #expect(q.terminalTheme == .dracula)
    #expect(q.terminalFont == "Menlo")
    #expect(q.terminalFontSize == 15)
    #expect(q.keyBar == [.key(.esc), .ctrl])
    #expect(!q.haptics && !q.autoOpenApprove && !q.showThinking && !q.showTools)
    #expect(q.chatKeyRowShown)
    #expect(q.sendAfterDictation)
}

@MainActor @Test func fontSizeIsClamped() throws {
    let p = Preferences(defaults: try freshDefaults())
    p.terminalFontSize = 40
    #expect(p.terminalFontSize == Preferences.fontSizes.upperBound)
    p.terminalFontSize = 2
    #expect(p.terminalFontSize == Preferences.fontSizes.lowerBound)
}

@MainActor @Test func launchArgumentStringsCount() throws {
    // `-herdz.chatKeyRow YES` and `-herdz.appearance light` arrive as strings.
    let d = try freshDefaults()
    d.set("YES", forKey: Preferences.Key.chatKeyRow)
    d.set("light", forKey: Preferences.Key.appearance)
    let p = Preferences(defaults: d)
    #expect(p.chatKeyRowShown)
    #expect(p.appearance == .light)
}

@Test func appearanceMapsToWindowStyle() {
    #expect(Appearance.system.uiStyle == .unspecified)
    #expect(Appearance.light.uiStyle == .light)
    #expect(Appearance.dark.uiStyle == .dark)
}

@MainActor @Test func appModelOwnsPreferencesOnItsDefaults() throws {
    let d = try freshDefaults()
    d.set(false, forKey: Preferences.Key.haptics)
    let app = AppModel(configs: MacConfigStore(defaults: d), defaults: d)
    #expect(!app.preferences.haptics)
}

@MainActor @Test func appearanceReachesEveryWindow() {
    let window = UIWindow()
    AppearanceApplier.apply(.light, to: [window])
    #expect(window.overrideUserInterfaceStyle == .light)
    AppearanceApplier.apply(.system, to: [window])
    #expect(window.overrideUserInterfaceStyle == .unspecified)
}
