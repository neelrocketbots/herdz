import SwiftUI
import HerdieCore

/// A full-width card button: icon and a word or two, at least 44 pt tall.
struct PromptButton: View {
    enum Role { case allow, deny, other }
    let title: String
    let symbol: String
    var role: Role = .other
    /// What VoiceOver says when the visible words are too short to.
    var spoken: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(foreground)
        }
        .buttonStyle(.borderedProminent)
        .tint(tint)
        .accessibilityLabel(spoken ?? title)
    }

    private var tint: Color {
        switch role {
        case .allow: Color(rgb: Palette.allowFill)
        case .deny: Color(rgb: Palette.denyFill)
        case .other: Color(.secondarySystemFill)
        }
    }

    private var foreground: Color {
        switch role {
        case .allow: Color(rgb: Palette.allowText)
        case .deny: Color(rgb: Palette.denyText)
        case .other: .primary
        }
    }
}

/// A one-to-four-line field for a note, feedback or a typed answer. Newlines are turned into spaces when sent.
struct NoteField: View {
    @Binding var text: String
    let placeholder: String
    let spoken: String

    var body: some View {
        // Centred: a vertical TextField gives the row no usable first baseline.
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: "text.bubble").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField(placeholder, text: $text, axis: .vertical)
                .lineLimit(1...4)
                // Typed as written: a note, a change or an answer must not gain a capital.
                .textInputAutocapitalization(.never)
                .accessibilityLabel(spoken)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .card()
    }
}
