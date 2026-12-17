import PaneCore
import SwiftUI

/// The open card near the window's bottom, over a dim that covers the rest (`PaneCard`). A click
/// on the dim cancels. The two come in together: the card rises a little as the dim fades in.
struct PaneCardLayer: View {
    let model: PaneModel
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    var body: some View {
        let size = model.shownLayout.windowContentSize
        ZStack {
            if let card = model.card {
                Color(nsColor: Theme.Palette.dropScrim)
                    .allowsHitTesting(false)
                    .overlay {
                        // Not the title row, where a press drags the window.
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture { model.dimClicked(card) }
                            .padding(.top, Theme.Window.titleRowHeight)
                    }
                    .accessibilityHidden(true)
                    .transition(
                        .asymmetric(
                            insertion: .opacity.animation(Theme.DialogCard.fade),
                            removal: .opacity.animation(Theme.DialogCard.leave)))
            }
            if let card = model.card {
                let placement = CardPlacement(
                    window: size, maxWidth: Theme.DialogCard.maxWidth, margin: Theme.DialogCard.margin,
                    top: Theme.Window.titleRowHeight, lift: Theme.DialogCard.lift * model.fullness)
                CardLayout(placement: placement) {
                    PaneCardView(model: model, card: card, width: placement.width)
                        // Fades as one picture, not part by part.
                        .compositingGroup()
                        .modifier(Rise(isOn: !reduceMotion))
                }
                .transition(transition)
                .id(ObjectIdentifier(card))
            }
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(model.card != nil)
    }

    private var reduceMotion: Bool { MotionOptions.reduceMotion(systemReduceMotion) }

    private var transition: AnyTransition {
        .asymmetric(
            insertion: .opacity.animation(reduceMotion ? Theme.DialogCard.fade : Theme.DialogCard.enter),
            removal: .opacity.animation(reduceMotion ? Theme.DialogCard.fade : Theme.DialogCard.leave))
    }
}

/// The short rise as a card comes in. A transition fades it but leaves its place alone.
private struct Rise: ViewModifier {
    let isOn: Bool
    @State private var hasRisen = false

    func body(content: Content) -> some View {
        content
            .offset(y: isOn && !hasRisen ? Theme.DialogCard.rise : 0)
            .onAppear { withAnimation(Theme.DialogCard.enter) { hasRisen = true } }
    }
}

/// Puts the one card where `CardPlacement` says for the height it asks for.
private struct CardLayout: Layout {
    let placement: CardPlacement

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { placement.window }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let offer = ProposedViewSize(width: placement.width, height: placement.maxHeight)
        for card in subviews {
            let frame = placement.frame(height: card.sizeThatFits(offer).height)
            card.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), anchor: .topLeading,
                proposal: ProposedViewSize(frame.size))
        }
    }
}

/// The card: a centred title, at most one line, what it asks for, then Cancel and the action,
/// equally wide, the action highlighted.
private struct PaneCardView: View {
    let model: PaneModel
    @Bindable var card: PaneCard
    let width: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.DialogCard.radius, style: .continuous)
        let strong = reduceTransparency || contrast == .increased
        VStack(spacing: 0) {
            title
                .font(Theme.Typeface.dialogTitle)
                .foregroundStyle(Color(nsColor: Theme.Palette.text))
                .lineLimit(1)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(card.title)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("card-title")
            if let line = card.line {
                Text(line)
                    .font(Theme.Typeface.dialogLine)
                    .foregroundStyle(Color(nsColor: Theme.Palette.textSecondary))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, Theme.DialogCard.lineGap)
            }
            content
            buttons
        }
        .multilineTextAlignment(.center)
        .padding(Theme.DialogCard.inset)
        .frame(width: width)
        .background(
            MenuSurface(shape: shape)
                .shadow(
                    color: .black.opacity(Theme.DialogCard.shadowOpacity), radius: Theme.DialogCard.shadowRadius,
                    y: Theme.DialogCard.shadowY)
        )
        .overlay(
            shape.strokeBorder(
                Color(nsColor: strong ? Theme.Palette.controlBoundary : Theme.Palette.menuPanelHairline),
                lineWidth: strong ? Theme.DialogCard.strongEdge : Theme.DialogCard.hairline
            )
            .allowsHitTesting(false)
        )
        // A click on the card itself is not a click outside it.
        .contentShape(shape)
        .onTapGesture {}
        .accessibilityElement(children: .contain)
        .accessibilityLabel(card.title)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { model.cancelCard() }
        .accessibilityIdentifier("card")
        .onAppear { card.takeFocus() }
    }

    /// Only the emulator's name gives way when the title is too long, in its middle.
    @ViewBuilder private var title: some View {
        if let name = card.subject.avdName, let range = card.title.range(of: name) {
            ViewThatFits(in: .horizontal) {
                ForEach(ShortenedName.candidates(name), id: \.self) { name in
                    Text(card.title.replacingCharacters(in: range, with: name))
                }
            }
        } else {
            Text(card.title)
        }
    }

    @ViewBuilder private var content: some View {
        switch card.content {
        case .question:
            Color.clear.frame(height: Theme.DialogCard.buttonsGap)
        case .link(let recent):
            CardField(
                card: card, index: 0, label: "Link", showsLabel: false, placeholder: "https:// or myapp://",
                isProblem: card.problem != nil, onSubmit: model.confirmCard
            )
            .padding(.top, Theme.DialogCard.bodyGap)
            problemLine
            if !recent.isEmpty { recentLinks(recent) }
        case .location:
            HStack(spacing: Theme.DialogCard.fieldPairGap) {
                CardField(card: card, index: 0, label: "Latitude", placeholder: "12.9716", onSubmit: model.confirmCard)
                CardField(card: card, index: 1, label: "Longitude", placeholder: "77.5946", onSubmit: model.confirmCard)
            }
            .padding(.top, Theme.DialogCard.bodyGap)
            .padding(.bottom, Theme.DialogCard.buttonsGap)
        case .recording(let url):
            // The box keeps its edges; what doesn't fit in it scrolls inside.
            CardScroll { recordingRow(url) }
                .modifier(CardList())
                .padding(.top, Theme.DialogCard.bodyGap)
                .padding(.bottom, Theme.DialogCard.buttonsGap)
        }
    }

    /// Cancel, then the action. Their labels are sized so the two capsules share the card's width.
    private var buttons: some View {
        let inner = width - 2 * Theme.DialogCard.inset - Theme.DialogCard.buttonGap
        let label = max(0, inner / 2 - 2 * Theme.Capsule.standardPadding)
        return HStack(spacing: Theme.DialogCard.buttonGap) {
            Button {
                model.cancelCard()
            } label: {
                Text("Cancel").frame(width: label)
            }
            .buttonStyle(NidusButtonStyle(kind: .secondary, focusLink: card.link(for: .cancel)))
            .overlay(CancelShade())
            .accessibilityIdentifier("card-cancel")
            Button {
                model.confirmCard()
            } label: {
                Text(card.action).frame(width: label)
            }
            .buttonStyle(NidusButtonStyle(kind: .primary, focusLink: card.link(for: .action)))
            .disabled(!card.canConfirm)
            .accessibilityIdentifier("card-action")
        }
    }

    // MARK: Open link

    /// One line's room is always kept. A second line grows the card upwards.
    private var problemLine: some View {
        ZStack(alignment: .topLeading) {
            Text(" ").accessibilityHidden(true)
            if let problem = card.problem {
                Text(problem)
                    .foregroundStyle(Color(nsColor: Theme.Palette.problemText))
                    .lineLimit(Theme.DialogCard.problemLines)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("card-problem")
                    .transition(.opacity)
            }
        }
        .font(Theme.Typeface.dialogLine)
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Theme.DialogCard.listLabelInset)
        .padding(.top, Theme.DialogCard.problemGap)
        .padding(.bottom, Theme.DialogCard.problemButtonsGap)
        .animation(Theme.DialogCard.fade, value: card.problem)
    }

    private func recentLinks(_ links: [String]) -> some View {
        VStack(alignment: .leading, spacing: Theme.DialogCard.listLabelGap) {
            Text("Recent")
                .font(Theme.Typeface.dialogLabel)
                .foregroundStyle(Color(nsColor: Theme.Palette.textSecondary))
                .padding(.leading, Theme.DialogCard.listLabelInset)
            CardScroll(shows: card.focusedItem) {
                VStack(spacing: Theme.DialogCard.listGap) {
                    ForEach(Array(links.enumerated()), id: \.offset) { index, link in
                        RecentLinkRow(link: link, focusLink: card.link(for: .item(index))) { card.onItem(card, index) }
                            .id(index)
                    }
                }
                .padding(Theme.DialogCard.listInset)
            }
            .modifier(CardList())
        }
        .disabled(card.isBusy)
        .padding(.bottom, Theme.DialogCard.buttonsGap)
    }

    // MARK: Export GIF

    /// The recording's whole name, so the date and time that tell recordings apart stay visible,
    /// over Choose another….
    private func recordingRow(_ url: URL) -> some View {
        VStack(alignment: .leading, spacing: Theme.DialogCard.fileGap) {
            Text(url.lastPathComponent)
                .font(Theme.Typeface.dialogField)
                .foregroundStyle(Color(nsColor: Theme.Palette.text))
                .lineLimit(Theme.DialogCard.fileNameLines)
                .truncationMode(.middle)
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading)
            Button("Choose another\u{2026}") { card.onItem(card, 0) }
                .buttonStyle(NidusButtonStyle(kind: .secondary, size: .small, focusLink: card.link(for: .item(0))))
                .overlay(CancelShade())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.DialogCard.fileInset)
    }
}

/// Lifts a secondary capsule off the dark card, whose surface is the capsule's own fill.
private struct CancelShade: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Capsule()
            .fill(Color(nsColor: Theme.Palette.shade))
            .opacity(colorScheme == .dark ? Theme.DialogCard.cancelShade : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// As tall as its content when there is room, else it scrolls, keeping the item `shows` in view.
private struct CardScroll<Content: View>: View {
    var shows: Int?
    @ViewBuilder let content: Content

    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollViewReader { proxy in
                ScrollView { content }
                    .onChange(of: shows) { if let shows { proxy.scrollTo(shows) } }
            }
        }
    }
}

/// The recessed box a list or a file sits in on a card.
private struct CardList: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.DialogCard.listRadius, style: .continuous)
        content
            .background(shape.fill(Color(nsColor: Theme.Palette.dialogList)))
            .clipShape(shape)
            .overlay(
                Hairline(
                    shape: shape, width: Theme.DialogCard.hairline, colour: Color(nsColor: Theme.Palette.hairline)
                )
                .allowsHitTesting(false))
    }
}

/// A one-line text field on a card (a value control: radius 8). Focused, it has the accent
/// ring; with a problem, a red one.
private struct CardField: View {
    @Bindable var card: PaneCard
    let index: Int
    let label: String
    var showsLabel = true
    let placeholder: String
    var isProblem = false
    let onSubmit: () -> Void
    @FocusState private var isFocused: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.DialogCard.fieldRadius, style: .continuous)
        let ring = isProblem ? Theme.Palette.problemText : (isFocused ? Theme.Palette.fieldFocus : nil)
        let halo = isProblem ? Theme.Palette.problemHalo : Theme.Palette.fieldFocusHalo
        let link = card.link(for: .field(index))
        VStack(alignment: .leading, spacing: Theme.DialogCard.fieldLabelGap) {
            if showsLabel {
                Text(label)
                    .font(Theme.Typeface.dialogLabel)
                    .foregroundStyle(Color(nsColor: Theme.Palette.textSecondary))
                    .padding(.leading, Theme.DialogCard.listLabelInset)
                    .accessibilityHidden(true)
            }
            TextField(
                label, text: $card.fields[index],
                prompt: Text(placeholder).foregroundStyle(Color(nsColor: Theme.Palette.textSecondary))
            )
            .textFieldStyle(.plain)
            .font(Theme.Typeface.dialogField)
            .foregroundStyle(Color(nsColor: Theme.Palette.text))
            .multilineTextAlignment(.leading)
            .focused($isFocused)
            .onSubmit(onSubmit)
            .padding(.horizontal, Theme.DialogCard.fieldPaddingH)
            .frame(height: Theme.DialogCard.fieldHeight)
            .background(shape.fill(Color(nsColor: Theme.Palette.dialogField)))
            .overlay(
                shape.strokeBorder(
                    Color(nsColor: ring ?? Theme.Palette.hairline),
                    lineWidth: ring == nil
                        ? Kit.hairlineWidth(Theme.DialogCard.hairline, contrast: contrast)
                        : Theme.DialogCard.fieldBorder)
            )
            .background(
                shape.inset(by: -Theme.DialogCard.fieldHalo)
                    .fill(Color(nsColor: halo).opacity(ring == nil ? 0 : 1))
            )
            .accessibilityLabel(label)
            .accessibilityIdentifier("card-field-\(index)")
        }
        .disabled(card.isBusy)
        .opacity(card.isBusy ? Theme.DialogCard.busyOpacity : 1)
        .onChange(of: link.requests) { isFocused = true }
        .onChange(of: isFocused) { if isFocused { card.fieldFocused(index) } }
        .onChange(of: card.fields[index]) { card.problem = nil }
    }
}

/// A recent link: a click, or Space with the keys on it, fills the field and opens it.
private struct RecentLinkRow: View {
    let link: String
    let focusLink: FocusLink
    let action: () -> Void
    @State private var isHovered = false
    @FocusState private var isFocused: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.DialogCard.rowRadius, style: .continuous)
        Button(action: action) {
            Text(link)
                .font(Theme.Typeface.dialogLink)
                .foregroundStyle(Color(nsColor: Theme.Palette.text))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Theme.DialogCard.rowPaddingH)
                .padding(.vertical, Theme.DialogCard.rowPaddingV)
                .background(
                    shape.fill(Color(nsColor: Theme.Palette.menuHighlight).opacity(isHovered || isFocused ? 1 : 0))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plainRow)
        .onHover { isHovered = $0 }
        .nidusFocusable($isFocused, enabled: true, onSpace: action)
        .onChange(of: focusLink.requests) { isFocused = true }
        .accessibilityLabel(link)
        .accessibilityHint("Opens this link.")
    }
}
