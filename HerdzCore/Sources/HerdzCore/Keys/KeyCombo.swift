import Foundation

/// One `terminal.keys` name: a key, plus the ctrl and alt the key row's latch armed.
public struct KeyCombo: Hashable, Sendable {
    /// hc's name without the latch's modifiers: "left", "ctrl+c", "r".
    public let base: String
    public let ctrl: Bool
    public let alt: Bool

    public init(_ key: TerminalKey, ctrl: Bool = false, alt: Bool = false) {
        base = key.hcName; self.ctrl = ctrl; self.alt = alt
    }

    /// A character typed while a modifier is armed. Nil for one hc has no plain name for (Task 0: a–z, 0–9).
    public init?(typed: Character, ctrl: Bool, alt: Bool) {
        let s = String(typed).lowercased()
        guard s.unicodeScalars.count == 1, let u = s.unicodeScalars.first,
              Self.typedAllowed.contains(u) else { return nil }
        base = s; self.ctrl = ctrl; self.alt = alt
    }

    /// The order hc accepts modifiers in (Task 0).
    public static let modifierOrder = ["ctrl", "alt", "shift"]
    /// Typed characters that become keys (Task 0).
    public static let typedAllowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789")

    public var hcName: String {
        var parts = base.split(separator: "+").map(String.init)
        let key = parts.removeLast()
        var mods = Set(parts)
        if ctrl { mods.insert("ctrl") }
        if alt { mods.insert("alt") }
        return (Self.modifierOrder.filter(mods.contains) + [key]).joined(separator: "+")
    }

    /// Could pick an option in a picker: Enter or a digit with any modifiers, or ctrl+m (CR) and ctrl+j (LF).
    public var selects: Bool {
        let parts = base.split(separator: "+").map(String.init)
        guard let key = parts.last else { return false }
        let hasCtrl = ctrl || parts.dropLast().contains("ctrl")
        return key == "enter" || (key.count == 1 && key.first?.isNumber == true) || (hasCtrl && (key == "m" || key == "j"))
    }

    /// Could answer a prompt that opens before hc presses it: anything that selects, or an arrow (moves the
    /// highlighted option). esc, ^C, tab and ⇧tab are not: they interrupt or switch modes, so they go while working.
    public var answersPrompt: Bool {
        selects || Self.arrows.contains(base.split(separator: "+").last.map(String.init) ?? "")
    }
    static let arrows: Set<String> = ["up", "down", "left", "right"]

    /// Could leave text in Claude Code's input: Up and Down recall history, Tab takes the suggestion, a digit or
    /// letter types, ctrl+r searches. Interrupts, cursor moves, mode switches, clears and view toggles don't.
    public var mayLeaveInputText: Bool { !Self.leavesNoText.contains(hcName) }
    static let leavesNoText: Set<String> = [
        "esc", "ctrl+c", "left", "right", "alt+left", "alt+right", "home", "end", "shift+tab",
        "ctrl+l", "ctrl+o", "ctrl+t", "ctrl+u", "backspace", "enter", "pageup", "pagedown",
    ]
}

/// ctrl and alt from the key row. Armed, they apply to the next key or typed character, then let go.
public struct ModifierLatch: Equatable, Sendable {
    public private(set) var ctrl = false
    public private(set) var alt = false
    public init() {}

    public var isArmed: Bool { ctrl || alt }

    public func isArmed(_ item: KeyBarItem) -> Bool {
        switch item {
        case .ctrl: ctrl
        case .alt: alt
        case .key: false
        }
    }

    public mutating func toggle(_ item: KeyBarItem) {
        switch item {
        case .ctrl: ctrl.toggle()
        case .alt: alt.toggle()
        case .key: break
        }
    }

    /// `key` with whatever is armed; the latch lets go.
    public mutating func combo(for key: TerminalKey) -> KeyCombo {
        let combo = KeyCombo(key, ctrl: ctrl, alt: alt)
        self = ModifierLatch()
        return combo
    }

    /// A tap on a bar item: a modifier toggles (nil); a key comes back as its combo and the latch lets go.
    public mutating func tap(_ item: KeyBarItem) -> KeyCombo? {
        switch item {
        case .ctrl, .alt:
            toggle(item)
            return nil
        case .key(let key):
            return combo(for: key)
        }
    }

    /// While armed, one character typed at the end of the draft is a key: the combo, and the draft without it.
    /// A paste or a mid-text edit is left alone (still armed). A character with no hc name stays typed, and the
    /// latch lets go.
    public mutating func intercept(old: String, new: String) -> (combo: KeyCombo, draft: String)? {
        guard isArmed, new.count == old.count + 1, new.hasPrefix(old), let c = new.last else { return nil }
        let combo = KeyCombo(typed: c, ctrl: ctrl, alt: alt)
        self = ModifierLatch()
        return combo.map { ($0, old) }
    }
}
