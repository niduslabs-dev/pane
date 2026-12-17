import PaneCore
import SwiftUI

/// The small window's content while nothing runs (board 30): the device's picture, its name and
/// Start; then the spinner and its line while it starts. It keeps its own size, centred, while
/// the window around it grows or shrinks.
struct SmallWindowContent: View {
    let model: PaneModel

    var body: some View {
        ZStack {
            if showsProgress {
                ProgressScreen(model: model)
                    .transition(fade)
            } else if model.avds.isEmpty, model.status == .noEmulator {
                NoEmulatorsSetUp(model: model)
                    .transition(fade)
            } else {
                StoppedDevice(model: model)
                    .transition(fade)
            }
            // A file dragged over the stopped window is refused with a card under the title bar.
            if model.isSmall {
                DropLayer(drop: model.drop, screenRadius: 0)
                    .padding(.top, Theme.Window.titleRowHeight)
            }
        }
        .frame(width: Theme.SmallWindow.size.width, height: Theme.SmallWindow.size.height)
        .coordinateSpace(.named(DropLayer.space))
    }

    private var fade: AnyTransition { .opacity.animation(Theme.SmallWindow.fade) }

    /// The device steps aside once the Starting… pill has shown.
    private var showsProgress: Bool {
        switch model.status {
        case .noEmulator, .shuttingDown: false
        case .starting: !model.showsStartingPill
        case .connecting, .booting, .live, .failed: true
        }
    }
}

/// The stopped device: its picture, name and model, then Start. While it is stopping, Start's
/// room is kept empty so nothing moves when it comes back. A failed start says why under Start,
/// Restart emulator takes Start's place when the emulator already runs out of reach (board 31),
/// and with two or more AVDs "Choose another emulator" opens their menu above the link.
private struct StoppedDevice: View {
    let model: PaneModel
    @State private var linkFrame = CGRect.zero
    @FocusState private var startIsFocused: Bool
    @FocusState private var linkIsFocused: Bool
    @AccessibilityFocusState private var voiceOverIsOnStart: Bool

    var body: some View {
        let stopping = model.status == .shuttingDown
        VStack(spacing: 0) {
            DevicePictureView(
                picture: DevicePicture(
                    spec: model.frameSpec, deviceSize: model.deviceSize, fitting: Theme.SmallWindow.pictureFit,
                    buttonDepth: Theme.SmallWindow.buttonDepth)
            )
            .frame(width: Theme.SmallWindow.pictureBox.width, height: Theme.SmallWindow.pictureBox.height)
            .accessibilityHidden(true)
            Text(model.title)
                .font(Theme.Typeface.screenTitle)
                .foregroundStyle(Color(nsColor: Theme.Palette.screenTitle))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("small-name")
                .padding(.top, Theme.SmallWindow.nameGap)
            Text(model.meta)
                .font(Theme.Typeface.screenMeta)
                .foregroundStyle(Color(nsColor: Theme.Palette.screenMeta))
                .accessibilityIdentifier("small-meta")
                .padding(.top, Theme.SmallWindow.metaGap)
            actions
                .opacity(stopping ? 0 : 1)
                .disabled(stopping)
                .accessibilityHidden(stopping)
                .animation(Theme.SmallWindow.fade, value: stopping)
        }
        .lineLimit(1)
        .truncationMode(.middle)
        .multilineTextAlignment(.center)
        .padding(.horizontal, Theme.SmallWindow.horizontalPadding)
        .padding(.top, Theme.SmallWindow.pictureTop)
        .dropStateContent(model.drop)
        .frame(maxHeight: .infinity, alignment: .top)
        .onAppear {
            startIsFocused = !stopping
            if model.isBlocked { voiceOverIsOnStart = true }
        }
        .onChange(of: stopping) { startIsFocused = !stopping }
        .onChange(of: model.startFocusRequests) { startIsFocused = !stopping }
        .onKeyPress(phases: .down, action: moveFocus)
    }

    /// Tab and Shift-Tab move between Start and the link. The window's own key loop stays on
    /// Start, so they are moved by hand.
    private func moveFocus(_ press: KeyPress) -> KeyPress.Result {
        let backTab: Character = "\u{19}"
        guard press.key == .tab || press.characters.first == backTab, model.avds.count >= 2,
            model.status == .noEmulator
        else { return .ignored }
        if startIsFocused { linkIsFocused = true } else { startIsFocused = true }
        return .handled
    }

    @ViewBuilder private var actions: some View {
        // An open menu or card has Return: Start gives it up until that closes.
        let takesReturn = model.menu == nil && model.card == nil && model.status == .noEmulator
        Button(model.isBlocked ? "Restart emulator…" : "Start", action: start)
            .buttonStyle(CapsuleButtonStyle(horizontalPadding: Theme.Capsule.startPadding))
            .keyboardShortcut(takesReturn ? .defaultAction : nil)
            .disabled(model.selectedAVD == nil)
            .accessibilityIdentifier("screen-start")
            .modifier(FocusRing(isFocused: startIsFocused, shape: Capsule()))
            .nidusFocusable($startIsFocused, enabled: model.selectedAVD != nil, onSpace: start)
            .accessibilityFocused($voiceOverIsOnStart)
            .padding(.top, Theme.SmallWindow.actionGap)
        if let problem = model.startProblem {
            Text(problem.sentence)
                .font(Theme.Typeface.screenMeta)
                .foregroundStyle(Color(nsColor: Theme.Palette.screenMeta))
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("small-problem")
                .padding(.top, Theme.SmallWindow.lineGap)
        }
        if model.avds.count >= 2 {
            Button(action: showEmulators) {
                Text("Choose another emulator")
                    .font(Theme.Typeface.link)
                    .foregroundStyle(Color(nsColor: Theme.Palette.screenLink))
                    .fixedSize()
            }
            .buttonStyle(.plainRow)
            .accessibilityIdentifier("screen-choose-emulator")
            .onGeometryChange(for: CGRect.self) {
                $0.frame(in: .global)
            } action: {
                linkFrame = $0
            }
            .modifier(
                FocusRing(
                    isFocused: linkIsFocused,
                    shape: RoundedRectangle(cornerRadius: Kit.Button.linkFocusRadius, style: .continuous))
            )
            .nidusFocusable($linkIsFocused, enabled: true, onSpace: showEmulators)
            .padding(.top, Theme.SmallWindow.lineGap)
        }
    }

    private func start() {
        if model.isBlocked { model.onRestartBlocked() } else { model.startSelectedEmulator() }
    }

    private func showEmulators() {
        model.onShowEmulators(CGPoint(x: linkFrame.midX, y: linkFrame.minY - Theme.AvdMenu.gap))
    }
}

/// Pane's drawn frame as a small picture, its screen a blue gradient.
private struct DevicePictureView: View {
    let picture: DevicePicture

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(picture.buttons, id: \.button) { button in
                let radius = Theme.SmallWindow.buttonRadius
                UnevenRoundedRectangle(
                    cornerRadii: RectangleCornerRadii(
                        topLeading: button.roundedCorners.contains(.topLeft) ? radius : 0,
                        bottomLeading: button.roundedCorners.contains(.bottomLeft) ? radius : 0,
                        bottomTrailing: button.roundedCorners.contains(.bottomRight) ? radius : 0,
                        topTrailing: button.roundedCorners.contains(.topRight) ? radius : 0)
                )
                .fill(Color(nsColor: Theme.Palette.frameButton))
                .frame(width: button.visibleRect.width, height: button.visibleRect.height)
                .offset(x: button.visibleRect.minX, y: button.visibleRect.minY)
            }
            RoundedRectangle(cornerRadius: picture.bodyRadius)
                .fill(Color(nsColor: Theme.Palette.frameBody))
                .strokeBorder(Color(nsColor: Theme.Palette.frameEdge), lineWidth: Theme.Frame.edgeWidth)
            RoundedRectangle(cornerRadius: picture.screenRadius)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(nsColor: Theme.Palette.pictureTop), Color(nsColor: Theme.Palette.pictureBottom),
                        ],
                        startPoint: .top, endPoint: .bottom)
                )
                .frame(width: picture.screenRect.width, height: picture.screenRect.height)
                .offset(x: picture.screenRect.minX, y: picture.screenRect.minY)
        }
        .frame(width: picture.bodySize.width, height: picture.bodySize.height, alignment: .topLeading)
    }
}

/// No emulators at all (board 3): nothing to start, so the window says so and offers the folder
/// instead.
private struct NoEmulatorsSetUp: View {
    let model: PaneModel
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: Theme.Screen.lineGap) {
            Text("No emulators set up.")
                .font(Theme.Typeface.screenTitle)
                .foregroundStyle(Color(nsColor: Theme.Palette.screenTitle))
            Text("Create one in Android Studio's Device Manager.")
                .font(Theme.Typeface.screenMeta)
                .foregroundStyle(Color(nsColor: Theme.Palette.screenMeta))
            Button("Show emulators in Finder", action: showFolder)
                .buttonStyle(ScreenSecondaryCapsuleStyle())
                .modifier(FocusRing(isFocused: isFocused, shape: Capsule()))
                .nidusFocusable($isFocused, enabled: true, onSpace: showFolder)
                .padding(.top, Theme.Screen.actionGap)
        }
        .multilineTextAlignment(.center)
        .dropStateContent(model.drop)
        .padding(.horizontal, Theme.SmallWindow.horizontalPadding)
        .onChange(of: model.startFocusRequests) { isFocused = true }
    }

    private func showFolder() { model.onCommand(.showEmulatorsInFinder) }
}
