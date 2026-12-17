import CoreGraphics

/// The stopped window's picture of a device: Pane's drawn frame at a small size (board 30).
///
/// The frame is drawn at its reference size, with the screen's long side `referenceScreenHeight`
/// points, and scaled down whole to fit a box, so a phone, a foldable and a tablet keep their own
/// shape, bezel and buttons. Rects are relative to the body's top left (y down).
public struct DevicePicture: Sendable, Equatable {
    public var bodySize: CGSize
    public var screenRect: CGRect
    public var bodyRadius: CGFloat
    public var screenRadius: CGFloat
    public var buttons: [DeviceFrameLayout.Button]

    /// - Parameter buttonDepth: how far a button stands out of the body in the picture.
    public init(spec: FrameSpec, deviceSize: PixelSize, fitting box: CGSize, buttonDepth: CGFloat) {
        let width = CGFloat(max(deviceSize.width, 1))
        let height = CGFloat(max(deviceSize.height, 1))
        let toReference = spec.referenceScreenHeight / max(width, height)
        let screen = CGSize(width: width * toReference, height: height * toReference)
        let body = CGSize(width: screen.width + 2 * spec.bezel, height: screen.height + 2 * spec.bezel)
        let scale = min(box.width / body.width, box.height / body.height)

        bodySize = CGSize(width: body.width * scale, height: body.height * scale)
        screenRect = CGRect(
            x: spec.bezel * scale, y: spec.bezel * scale, width: screen.width * scale, height: screen.height * scale)
        bodyRadius = spec.bodyRadius * scale
        screenRadius = spec.screenRadius * scale
        var small = spec
        small.buttonDepth = buttonDepth
        buttons = DeviceFrameLayout.placeButtons(
            spec.buttons, on: CGRect(origin: .zero, size: bodySize), scale: scale, spec: small)
    }
}

extension DeviceFrameLayout {
    /// The same device drawn as large as fits in a window of `size`, centred between the title
    /// row and the toolbar's band. The window's growing and shrinking morph between this and the
    /// full layout (`interpolated`), so the device grows with the window.
    public static func fitted(
        in size: CGSize, spec: FrameSpec, deviceSize: PixelSize, quadrants: Int
    ) -> DeviceFrameLayout {
        let height = screenHeight(
            fitting: size, spec: spec, deviceSize: deviceSize, quadrants: quadrants,
            range: 1...spec.referenceScreenHeight)
        var layout = DeviceFrameLayout(
            spec: spec, deviceSize: deviceSize, screenHeight: height, quadrants: quadrants)
        let dx = (size.width - layout.windowContentSize.width) / 2
        let dy = (size.height - layout.windowContentSize.height) / 2
        layout.bodyRect = layout.bodyRect.offsetBy(dx: dx, dy: dy)
        layout.screenRect = layout.screenRect.offsetBy(dx: dx, dy: dy)
        layout.buttons = layout.buttons.map { button in
            var moved = button
            moved.visibleRect = button.visibleRect.offsetBy(dx: dx, dy: dy)
            moved.hitRect = button.hitRect.offsetBy(dx: dx, dy: dy)
            return moved
        }
        layout.windowContentSize = size
        return layout
    }
}
