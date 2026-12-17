import CoreGraphics

/// What a card in the window is about. The card closes when the window no longer shows it, and
/// its action runs only while it does.
public struct CardSubject: Sendable, Equatable {
    /// The AVD the window showed as the card opened.
    public var avdName: String?
    /// The emulator's PID, for a card about the emulator itself.
    public var pid: Int32?
    /// The emulator Pane can't reach, for a card that offers to restart it.
    public var occupant: EmulatorProcess?

    public init(avdName: String?, pid: Int32? = nil, occupant: EmulatorProcess? = nil) {
        self.avdName = avdName
        self.pid = pid
        self.occupant = occupant
    }

    /// Whether the window, which now shows `current`, still shows this.
    public func isShown(by current: CardSubject) -> Bool {
        guard avdName == current.avdName else { return false }
        if let pid, pid != current.pid { return false }
        if let occupant, occupant != current.occupant { return false }
        return true
    }
}

/// Where a card sits: centred, near the window's bottom, inside the window at every size.
public struct CardPlacement: Sendable, Equatable {
    public var window: CGSize
    public var maxWidth: CGFloat
    /// The least room between the card and the window's sides and bottom.
    public var margin: CGFloat
    /// The card stays below this (the title row).
    public var top: CGFloat
    /// From the window's bottom to the card's, when there is room.
    public var lift: CGFloat

    public init(window: CGSize, maxWidth: CGFloat, margin: CGFloat, top: CGFloat, lift: CGFloat) {
        self.window = window
        self.maxWidth = maxWidth
        self.margin = margin
        self.top = top
        self.lift = lift
    }

    public var width: CGFloat { max(0, min(maxWidth, window.width - 2 * margin)) }
    /// A taller card scrolls inside.
    public var maxHeight: CGFloat { max(0, window.height - top - margin) }

    /// The frame of a card that wants to be `height` tall. A tall one gives up its lift before
    /// it has to scroll.
    public func frame(height: CGFloat) -> CGRect {
        let height = min(height, maxHeight)
        let bottom = min(max(lift, margin), max(margin, window.height - top - height))
        return CGRect(
            x: (window.width - width) / 2, y: window.height - bottom - height, width: width, height: height)
    }
}

/// Tab inside a card: from the last stop to the first and back.
public enum FocusCycle {
    /// The stop after (or before) `current`. With none focused: the first (or the last).
    public static func next<Stop: Equatable>(after current: Stop?, in stops: [Stop], backwards: Bool = false) -> Stop? {
        guard !stops.isEmpty else { return nil }
        guard let index = current.flatMap(stops.firstIndex(of:)) else { return backwards ? stops.last : stops.first }
        return stops[(index + (backwards ? -1 : 1) + stops.count) % stops.count]
    }
}

/// A name that gives way in its middle, so the words around it stay whole.
public enum ShortenedName {
    /// The least of a name that still tells it apart.
    static let shortest = 4

    /// The name, then every shorter form of it, longest first: "dev_an…oid36".
    public static func candidates(_ name: String) -> [String] {
        guard name.count > shortest else { return [name] }
        return [name]
            + (shortest..<name.count).reversed().map { kept in
                name.prefix((kept + 1) / 2) + "\u{2026}" + name.suffix(kept / 2)
            }
    }
}
