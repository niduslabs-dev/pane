import CoreGraphics

/// The one place an emulator's window has: its centre, in screen coordinates (y up), shared by
/// the small and the full size.
///
/// A window that doesn't fit around its spot is shifted to stay on the screen, but the spot
/// stays where it is, so the next size change comes back to it.
public struct WindowSpot: Sendable, Equatable {
    public var centre: CGPoint

    public init(centre: CGPoint) { self.centre = centre }

    public init(frame: CGRect) { centre = CGPoint(x: frame.midX, y: frame.midY) }

    /// The spot of a window saved by its top left corner, as Pane did before it had two sizes.
    public init(topLeft: CGPoint, size: CGSize) {
        centre = CGPoint(x: topLeft.x + size.width / 2, y: topLeft.y - size.height / 2)
    }

    /// The frame for a window of `size` around the spot, shifted to fit in `visible`. A window
    /// taller than the screen keeps its title bar on it and hangs off the bottom.
    public func frame(size: CGSize, in visible: CGRect?) -> CGRect {
        var origin = CGPoint(x: centre.x - size.width / 2, y: centre.y - size.height / 2)
        if let visible {
            origin.x = min(max(origin.x, visible.minX), visible.maxX - size.width)
            origin.y = min(max(origin.y, visible.minY), visible.maxY - size.height)
        }
        return CGRect(origin: origin, size: size)
    }

    /// The frame on a Mac with these `screens` (their visible frames). `staysExact`: a window the
    /// user may have left partly off the screen comes back exactly there, and is only pulled in
    /// when no screen shows it. Otherwise it is shifted to fit the screen it is on.
    public func frame(size: CGSize, screens: [CGRect], staysExact: Bool) -> CGRect {
        let exact = frame(size: size, in: nil)
        func shown(on screen: CGRect) -> CGFloat {
            let part = screen.intersection(exact)
            return part.isNull ? 0 : part.width * part.height
        }
        let best = screens.max { shown(on: $0) < shown(on: $1) }
        if staysExact, let best, shown(on: best) > 0 { return exact }
        return frame(size: size, in: best)
    }
}
