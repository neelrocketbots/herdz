import SwiftUI

extension View {
    /// `sensoryFeedback`, silent when Settings › Haptics is off.
    func haptic<T: Equatable>(_ feedback: SensoryFeedback, trigger: T, when condition: @escaping (T, T) -> Bool = { _, _ in true }) -> some View {
        modifier(HapticModifier(feedback: feedback, trigger: trigger, condition: condition))
    }
}

private struct HapticModifier<T: Equatable>: ViewModifier {
    @Environment(Preferences.self) private var prefs
    let feedback: SensoryFeedback
    let trigger: T
    let condition: (T, T) -> Bool

    func body(content: Content) -> some View {
        content.sensoryFeedback(feedback, trigger: trigger) { old, new in prefs.haptics && condition(old, new) }
    }
}
