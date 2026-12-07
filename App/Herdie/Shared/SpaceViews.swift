import SwiftUI
import HerdieCore

extension Color {
    init(rgb: UInt32) {
        self.init(red: Double((rgb >> 16) & 0xFF) / 255, green: Double((rgb >> 8) & 0xFF) / 255, blue: Double(rgb & 0xFF) / 255)
    }

    /// A space's colour (stable hash of its id into `SpacePalette`).
    static func space(_ key: String) -> Color { Color(rgb: SpacePalette.color(for: key)) }
}

/// Rounded-square letter tile in the space's colour.
struct LetterTile: View {
    let name: String
    let colorKey: String
    var size: CGFloat = 30

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(Color.space(colorKey).gradient)
            .frame(width: size, height: size)
            .overlay {
                Text(initial).font(.system(size: size * 0.5, weight: .bold, design: .rounded)).foregroundStyle(.white)
            }
            .accessibilityHidden(true)
    }

    private var initial: String { name.first.map { String($0).uppercased() } ?? "?" }
}
