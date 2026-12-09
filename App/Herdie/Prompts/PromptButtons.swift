import SwiftUI
import HerdieCore

/// A full-width card button: icon and a word or two, at least 44 pt tall. Allow is the one prominent button; Deny
/// is glass with red words (it refuses, it destroys nothing); everything else is plain glass.
struct PromptButton: View {
    enum Role { case allow, deny, other }
    let title: String
    let symbol: String
    var role: Role = .other
    /// What VoiceOver says when the visible words are too short to.
    var spoken: String? = nil
    let action: () -> Void

    var body: some View {
        let button = Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(foreground)
        }
        .accessibilityLabel(spoken ?? title)
        switch role {
        case .allow: button.buttonStyle(.glassProminent).tint(Color(rgb: Palette.allowFill))
        case .deny, .other: button.buttonStyle(.glass)
        }
    }

    private var foreground: Color {
        switch role {
        case .allow: Color(rgb: Palette.allowText)
        case .deny: .red
        case .other: .primary
        }
    }
}

/// A one-to-four-line field for a note, feedback or a typed answer. Everything is sent on one line, so Return
/// doesn't add a line: it puts the keyboard away (pasted newlines become spaces).
struct NoteField: View {
    @Binding var text: String
    let placeholder: String
    let spoken: String
    @FocusState private var focused: Bool

    var body: some View {
        // Centred: a vertical TextField gives the row no usable first baseline.
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: "text.bubble").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField(placeholder, text: $text, axis: .vertical)
                .lineLimit(1...4)
                // Typed as written: a note, a change or an answer must not gain a capital.
                .textInputAutocapitalization(.never)
                .submitLabel(.done)
                .focused($focused)
                .accessibilityLabel(spoken)
                .onChange(of: text) { old, new in
                    guard new.contains("\n") else { return }
                    // One Return typed at the end: done. Anything else (a paste): spaces.
                    if new.hasSuffix("\n"), new.dropLast() == old {
                        text = old
                        focused = false
                    } else {
                        text = new.replacingOccurrences(of: "\n", with: " ")
                    }
                }
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .card()
    }
}
