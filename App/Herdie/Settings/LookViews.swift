import SwiftUI
import HerdieCore

/// Settings > Appearance: System, Light, Dark, each with its symbol.
struct AppearancePicker: View {
    @Environment(Preferences.self) private var prefs

    var body: some View {
        List(Appearance.allCases) { a in
            Button { prefs.appearance = a } label: {
                HStack {
                    Label(a.title, systemImage: a.symbol).foregroundStyle(.primary)
                    Spacer()
                    if a == prefs.appearance { Image(systemName: "checkmark").foregroundStyle(.tint) }
                }
                .frame(minHeight: 44)
            }
            .accessibilityAddTraits(a == prefs.appearance ? .isSelected : [])
        }
        .navigationTitle("Appearance")
    }
}

/// Settings > Terminal theme: each theme drawn as a small code sample; at accessibility sizes the sample
/// sits above the name, so the name never breaks mid-word.
struct ThemePicker: View {
    @Environment(Preferences.self) private var prefs
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        List(TerminalTheme.all) { theme in
            Button { prefs.terminalThemeID = theme.id } label: {
                HStack(spacing: 12) {
                    if typeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 6) {
                            ThemeSample(theme: theme)
                            Text(theme.name).foregroundStyle(.primary)
                        }
                    } else {
                        ThemeSample(theme: theme).frame(width: 120)
                        Text(theme.name).foregroundStyle(.primary)
                    }
                    Spacer(minLength: 0)
                    if theme.id == prefs.terminalThemeID { Image(systemName: "checkmark").foregroundStyle(.tint) }
                }
                .frame(minHeight: 44)
            }
            .accessibilityLabel(theme.name)
            .accessibilityAddTraits(theme.id == prefs.terminalThemeID ? .isSelected : [])
        }
        // Inline: "Terminal theme" as a large title truncates at accessibility sizes.
        .navigationTitle("Terminal theme")
        .navigationBarTitleDisplayMode(.inline)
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
    /// Each family is drawn in itself at body size, following Dynamic Type.
    @ScaledMetric(relativeTo: .body) private var nameSize: CGFloat = 17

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
                Text(title).font(TerminalFonts.font(family: family, size: nameSize)).foregroundStyle(.primary)
                Spacer()
                if family == prefs.terminalFont { Image(systemName: "checkmark").foregroundStyle(.tint) }
            }
            .frame(minHeight: 44)
        }
        .accessibilityAddTraits(family == prefs.terminalFont ? .isSelected : [])
    }
}
