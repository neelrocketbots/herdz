/// How a phone-made space, tab or terminal gets into Herdr's layout. Decided by the plan 3 spike
/// (research/spikes-plan3.md); a button whose recipe is `.unsupported` is hidden.
public enum LayoutRecipe: Sendable, Equatable {
    /// Herdr builds it by itself from the `herdr.space` / `herdr.tab` labels on `terminal.run`.
    case labels
    /// Herdie must also write the `herdr-app` doc (versioned `doc.set`).
    case doc
    /// Not possible from the phone: the button is hidden.
    case unsupported
}

public enum LayoutCapabilities {
    /// Spike verdict (a).
    public static let newSpace: LayoutRecipe = .labels
    /// Spike verdict (b).
    public static let newTab: LayoutRecipe = .labels
    /// Spike verdict (c). Also gates Restart, which re-runs a terminal into the same tab.
    public static let newTerminal: LayoutRecipe = .labels
}
