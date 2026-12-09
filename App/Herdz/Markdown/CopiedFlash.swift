import SwiftUI

/// The "Copied" confirmation after tapping inline code: shown for about a second, wherever the screen puts it.
@MainActor @Observable final class CopiedFlash {
    private(set) var visible = false
    private var hide: Task<Void, Never>?

    func show() {
        visible = true
        hide?.cancel()
        hide = Task {
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { visible = false }
        }
    }
}

extension EnvironmentValues {
    @Entry var copiedFlash: CopiedFlash? = nil
}

struct CopiedCapsule: View {
    let flash: CopiedFlash
    var body: some View {
        ZStack {
            if flash.visible {
                Label("Copied", systemImage: "checkmark")
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .glassEffect(.regular, in: .capsule)
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
                    .accessibilityHidden(true)   // ChatMarkdown announces it
            }
        }
        .animation(.easeOut(duration: 0.15), value: flash.visible)
        .allowsHitTesting(false)
    }
}

/// A screen with its own "Copied" capsule, near the bottom. Chat has its own, above the composer.
private struct CopiedFlashHost: ViewModifier {
    @State private var flash = CopiedFlash()
    func body(content: Content) -> some View {
        content
            .environment(\.copiedFlash, flash)
            .overlay(alignment: .bottom) { CopiedCapsule(flash: flash).padding(.bottom, 24) }
    }
}

extension View {
    func copiedFlashHost() -> some View { modifier(CopiedFlashHost()) }
}
