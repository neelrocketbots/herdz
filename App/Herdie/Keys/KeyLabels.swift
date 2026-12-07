import HerdieCore

extension TerminalKey {
    /// Text for keys with no good symbol.
    var label: String {
        switch self {
        case .esc: "esc"
        case .ctrlC: "^C"
        case .shiftTab: "⇧tab"
        case .home: "home"
        case .end: "end"
        case .pageUp: "pgup"
        case .pageDown: "pgdn"
        case .ctrlR: "^R"
        case .ctrlO: "^O"
        case .ctrlT: "^T"
        case .ctrlU: "^U"
        case .ctrlD: "^D"
        case .ctrlL: "^L"
        case .ctrlZ: "^Z"
        case .one: "1"
        case .two: "2"
        case .three: "3"
        default: spokenName
        }
    }

    /// SF Symbol, where one reads clearly.
    var symbol: String? {
        switch self {
        case .tab: "arrow.right.to.line"
        case .left: "arrow.left"
        case .up: "arrow.up"
        case .down: "arrow.down"
        case .right: "arrow.right"
        case .enter: "return"
        case .backspace: "delete.left"
        default: nil
        }
    }

    var spokenName: String {
        switch self {
        case .esc: "Escape"
        case .ctrlC: "Control C"
        case .tab: "Tab"
        case .shiftTab: "Shift Tab"
        case .left: "Left arrow"
        case .up: "Up arrow"
        case .down: "Down arrow"
        case .right: "Right arrow"
        case .enter: "Return"
        case .home: "Home"
        case .end: "End"
        case .pageUp: "Page up"
        case .pageDown: "Page down"
        case .backspace: "Delete"
        case .ctrlR: "Control R"
        case .ctrlO: "Control O"
        case .ctrlT: "Control T"
        case .ctrlU: "Control U"
        case .ctrlD: "Control D"
        case .ctrlL: "Control L"
        case .ctrlZ: "Control Z"
        case .one: "1"
        case .two: "2"
        case .three: "3"
        }
    }
}

extension KeyBarItem {
    var label: String {
        switch self {
        case .ctrl: "ctrl"
        case .alt: "alt"
        case .key(let key): key.label
        }
    }

    var symbol: String? { if case .key(let key) = self { key.symbol } else { nil } }

    var spokenName: String {
        switch self {
        case .ctrl: "Control"
        case .alt: "Alt"
        case .key(let key): key.spokenName
        }
    }
}
