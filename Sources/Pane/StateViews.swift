import AppKit
import PaneCore
import SwiftUI

/// Starting or booting: a spinner and a `blurSwap` status line, with Stop on a slow start. It
/// fills the small window, or the device's empty screen when the window kept its full size
/// (Restart, Reconnecting…).
struct ProgressScreen: View {
    let model: PaneModel
    @FocusState private var stopIsFocused: Bool

    var body: some View {
        VStack(spacing: Theme.Screen.progressGap) {
            Spinner(colour: Theme.Palette.screenMeta)
            StatusLine(text: statusText)
                .font(Theme.Typeface.status)
                .foregroundStyle(Color(nsColor: Theme.Palette.screenMeta))
            if model.offersStop {
                Button("Stop") { model.stopStarting() }
                    .buttonStyle(ScreenSecondaryCapsuleStyle())
                    .keyboardShortcut(model.menu == nil ? .defaultAction : nil)
                    .accessibilityIdentifier("screen-stop")
                    .modifier(FocusRing(isFocused: stopIsFocused, shape: Capsule()))
                    .nidusFocusable($stopIsFocused, enabled: true) { model.stopStarting() }
                    .onAppear { stopIsFocused = model.isSmall }
                    .onChange(of: model.startFocusRequests) { stopIsFocused = true }
                    .padding(.top, Theme.Screen.actionGap - Theme.Screen.progressGap)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, Theme.Screen.horizontalPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeOut(duration: Theme.StatusSwap.fadeDuration), value: model.offersStop)
    }

    /// A start that isn't live 30 s after the press says so, and Stop appears.
    private var statusText: String {
        switch model.status {
        // Live: the line as it was, while it fades out of the growing window.
        case .starting, .booting, .live:
            if model.isSlowStart {
                "Still starting. This can take a minute."
            } else if model.status == .starting {
                "Starting \(model.title)…"
            } else {
                "Booting Android…"
            }
        default: model.reconnectAttempt > 0 ? "Reconnecting…" : "Connecting…"
        }
    }
}

/// The small spinner in a colour of its own (board 30): macOS's takes no tint and is too faint to
/// see on the light window (about 2:1). Eight spokes, the brightest stepping round.
struct Spinner: View {
    let colour: NSColor

    var body: some View {
        TimelineView(.periodic(from: .now, by: Theme.Spinner.step)) { context in
            let spokes = Theme.Spinner.spokes
            let leading = Int(context.date.timeIntervalSinceReferenceDate / Theme.Spinner.step) % spokes
            ZStack {
                ForEach(0..<spokes, id: \.self) { spoke in
                    // The leading spoke is solid; each one behind it is fainter.
                    let behind = (leading - spoke + spokes) % spokes
                    let strength = 1 - Double(behind) / Double(spokes - 1)
                    Capsule()
                        .fill(Color(nsColor: colour))
                        .opacity(Theme.Spinner.faintest + (1 - Theme.Spinner.faintest) * strength)
                        .frame(width: Theme.Spinner.spokeWidth, height: Theme.Spinner.spokeLength)
                        .offset(y: -Theme.Spinner.spokeOffset)
                        .rotationEffect(.degrees(360 * Double(spoke) / Double(spokes)))  // design-ok: a full turn
                }
            }
        }
        .frame(width: Theme.Spinner.size, height: Theme.Spinner.size)
        .accessibilityElement()
        .accessibilityLabel("In progress")
        .accessibilityAddTraits(.updatesFrequently)
    }
}

/// A status line that swaps in place (`blurSwap`): the old text blurs and drifts up as the new
/// one sharpens in from below. Reduce Motion makes it a plain crossfade.
struct StatusLine: View {
    let text: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Text(text)
                .lineLimit(1)
                .truncationMode(.middle)
                .id(text)
                .transition(reduceMotion ? .opacity : .blurSwap)
        }
        .animation(
            reduceMotion
                ? .easeInOut(duration: Theme.StatusSwap.fadeDuration)
                : .spring(response: Theme.StatusSwap.springResponse, dampingFraction: Theme.StatusSwap.springDamping),
            value: text
        )
        .accessibilityElement(children: .combine)
    }
}

private struct BlurSwapModifier: ViewModifier {
    let blur: CGFloat
    let offsetY: CGFloat
    let opacity: Double

    func body(content: Content) -> some View {
        content.blur(radius: blur).offset(y: offsetY).opacity(opacity)
    }
}

extension AnyTransition {
    static var blurSwap: AnyTransition {
        .asymmetric(
            insertion: .modifier(
                active: BlurSwapModifier(blur: Theme.StatusSwap.blur, offsetY: Theme.StatusSwap.offsetY, opacity: 0),
                identity: BlurSwapModifier(blur: 0, offsetY: 0, opacity: 1)),
            removal: .modifier(
                active: BlurSwapModifier(blur: Theme.StatusSwap.blur, offsetY: -Theme.StatusSwap.offsetY, opacity: 0),
                identity: BlurSwapModifier(blur: 0, offsetY: 0, opacity: 1))
        )
    }
}

/// Can't connect (canvas error state): a card in the frame's place with Restart emulator.
/// Restarting an emulator Pane didn't start asks first.
struct ErrorCard: View {
    let model: PaneModel
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(spacing: Theme.ErrorCard.gap) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: Theme.ErrorCard.glyphSize, weight: .light))
                .foregroundStyle(Color(nsColor: Theme.Palette.textSecondary))
                .accessibilityHidden(true)
            Text("Can't reach \(model.title).")
                .font(Theme.Typeface.cardTitle)
                .foregroundStyle(Color(nsColor: Theme.Palette.text))
            Text("Pane couldn't connect to it. Restarting the emulator usually fixes this.")
                .font(Theme.Typeface.cardBody)
                .foregroundStyle(Color(nsColor: Theme.Palette.textSecondary))
                .fixedSize(horizontal: false, vertical: true)
            Button("Restart emulator") { restart() }
                .buttonStyle(CapsuleButtonStyle(horizontalPadding: Theme.Capsule.standardPadding))
                .padding(.top, Theme.ErrorCard.actionExtraGap)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, Theme.ErrorCard.horizontalPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: Theme.ErrorCard.radius, style: .continuous)
                .fill(Color(nsColor: Theme.Palette.card))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.ErrorCard.radius, style: .continuous)
                .strokeBorder(
                    Color(nsColor: Theme.Palette.hairline),
                    lineWidth: contrast == .increased
                        ? Theme.ErrorCard.hairlineIncreasedContrast : Theme.ErrorCard.hairline)
        )
    }

    private func restart() {
        if model.ownsEmulator {
            model.restartEmulator()
            return
        }
        guard let window = model.screenView.window ?? NSApp.windows.first(where: { $0 is PaneWindow }) else { return }
        SheetPresenter.confirm(
            on: window, message: "Restart \(model.title)?",
            detail: "Pane didn't start this emulator. Restarting it closes any apps running on it.",
            action: "Restart emulator"
        ) { model.restartEmulator() }
    }
}

/// The secondary capsule on the always-dark screen: a raised ink surface with a hairline.
struct ScreenSecondaryCapsuleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.Typeface.screenSecondary)
            .foregroundStyle(Color(nsColor: Theme.Palette.screenTitle))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, Theme.Capsule.standardPadding)
            .frame(height: Theme.Capsule.height)
            .background(Capsule().fill(Color(nsColor: Theme.Palette.screenSecondary)))
            .overlay(
                Capsule().strokeBorder(
                    Color(nsColor: Theme.Palette.screenSecondaryEdge), lineWidth: Theme.Capsule.border)
            )
            .overlay(
                Capsule().fill(
                    Color(nsColor: Theme.Palette.screenShade)
                        .opacity(configuration.isPressed ? Theme.Toolbar.pressedOpacity : 0))
            )
            .contentShape(Capsule())
    }
}

/// A borderless button for menu rows, links and list rows that dims exactly once when
/// disabled: to `opacity.disabled`, in place. SwiftUI's `.plain` style dims a disabled label on
/// its own, so a row that set the opacity too showed at about 0.22.
struct PlainRowButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(isEnabled ? 1 : Theme.Opacity.disabled)
    }
}

extension ButtonStyle where Self == PlainRowButtonStyle {
    static var plainRow: PlainRowButtonStyle { PlainRowButtonStyle() }
}

/// The primary capsule (`actionPrimary`): moss, white semibold text, a shade darker under the
/// pointer and darker again while pressed, dimmed in place when disabled.
struct CapsuleButtonStyle: ButtonStyle {
    let horizontalPadding: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        CapsuleButtonBody(configuration: configuration, horizontalPadding: horizontalPadding)
    }
}

private struct CapsuleButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let horizontalPadding: CGFloat
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    private var fill: NSColor {
        if configuration.isPressed { return Theme.Palette.actionPrimaryPressed }
        return isHovered ? Theme.Palette.actionPrimaryHover : Theme.Palette.actionPrimary
    }

    var body: some View {
        configuration.label
            .font(Theme.Typeface.capsule)
            .foregroundStyle(Color(nsColor: Theme.Palette.onAction))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, horizontalPadding)
            .frame(height: Theme.Capsule.height)
            .background(Capsule().fill(Color(nsColor: fill)))
            .contentShape(Capsule())
            .onHover { isHovered = $0 && isEnabled }
            .animation(.easeOut(duration: Theme.Toolbar.hoverDuration), value: isHovered)
            .opacity(isEnabled ? 1 : Theme.Capsule.disabledOpacity)
    }
}
