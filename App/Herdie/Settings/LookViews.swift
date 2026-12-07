import SwiftUI
import HerdieCore

/// Settings > Terminal theme: each theme drawn as a small code sample.
struct ThemePicker: View {
    @Environment(Preferences.self) private var prefs

    var body: some View {
        List(TerminalTheme.all) { theme in
            Button { prefs.terminalThemeID = theme.id } label: {
                HStack(spacing: 12) {
                    ThemeSample(theme: theme).frame(width: 120)
                    Text(theme.name).foregroundStyle(.primary)
                    Spacer()
                    if theme.id == prefs.terminalThemeID { Image(systemName: "checkmark").foregroundStyle(.tint) }
                }
                .frame(minHeight: 44)
            }
            .accessibilityAddTraits(theme.id == prefs.terminalThemeID ? .isSelected : [])
        }
        .navigationTitle("Terminal theme")
    }
}

struct ThemeSample: View {
    let theme: TerminalTheme
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(theme.attributed([SyntaxToken(.keyword, "let "), SyntaxToken(.plain, "n = "), SyntaxToken(.number, "42")]))
            Text(theme.attributed([SyntaxToken(.string, "\"ok\" "), SyntaxToken(.comment, "// done")]))
        }
        .font(.system(.caption2, design: .monospaced))
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.backgroundColor, in: .rect(cornerRadius: 8))
        .accessibilityHidden(true)
    }
}

/// Settings > Font: System (SF Mono) and the device's monospaced families, each drawn in itself, plus the size.
struct FontPicker: View {
    @Environment(Preferences.self) private var prefs
    @State private var families: [String] = []

    var body: some View {
        @Bindable var prefs = prefs
        List {
            Section {
                Text("~/herdie $ ls -la").terminalFont()
                    .foregroundStyle(prefs.terminalTheme.foregroundColor)
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(prefs.terminalTheme.backgroundColor, in: .rect(cornerRadius: 10))
                    .accessibilityHidden(true)
                Stepper(value: $prefs.terminalFontSize, in: Preferences.fontSizes, step: 1) {
                    Label("\(Int(prefs.terminalFontSize))", systemImage: "textformat.size")
                }
                .accessibilityLabel("Size")
                .accessibilityValue("\(Int(prefs.terminalFontSize)) points")
            }
            Section {
                row("", title: "System")
                ForEach(families, id: \.self) { row($0, title: $0) }
            }
        }
        .navigationTitle("Font")
        .task { families = TerminalFonts.families() }
    }

    private func row(_ family: String, title: String) -> some View {
        Button { prefs.terminalFont = family } label: {
            HStack {
                Text(title).font(TerminalFonts.font(family: family, size: 17)).foregroundStyle(.primary)
                Spacer()
                if family == prefs.terminalFont { Image(systemName: "checkmark").foregroundStyle(.tint) }
            }
            .frame(minHeight: 44)
        }
        .accessibilityAddTraits(family == prefs.terminalFont ? .isSelected : [])
    }
}
