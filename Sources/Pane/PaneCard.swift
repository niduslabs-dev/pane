import AppKit
import Carbon.HIToolbox
import Foundation
import Observation
import PaneCore

/// A question or a small form on the card inside Pane's window (`PaneCardLayer` draws it).
/// Return runs the action, Esc cancels, Tab moves inside the card. One per window.
@MainActor
@Observable
final class PaneCard {
    enum Content: Equatable {
        case question
        case link(recent: [String])
        case location
        case recording(URL)
    }

    /// What the keys can be on.
    enum Stop: Hashable {
        case field(Int)
        /// A recent link, or Choose another….
        case item(Int)
        case cancel
        case action
    }

    enum KeyResult: Equatable {
        case confirm
        case cancel
        /// Taken, and nothing else may have it.
        case handled
        /// For whatever has focus in the card.
        case passed
    }

    let title: String
    let line: String?
    let action: String
    let content: Content
    let subject: CardSubject
    /// The fields' text: the link, or latitude and longitude.
    var fields: [String]
    /// Why the link didn't open, under its field.
    var problem: String?
    /// Android is answering: the form waits, Cancel still works.
    var isBusy = false
    /// The action closes the card first. The link's card stays up to say what went wrong.
    var closesOnConfirm: Bool { if case .link = content { false } else { true } }

    @ObservationIgnored let onConfirm: (PaneCard) -> Void
    @ObservationIgnored let onItem: (PaneCard, Int) -> Void
    /// When the card opened, in the events' own time.
    @ObservationIgnored let openedAt: TimeInterval
    @ObservationIgnored private var links: [Stop: FocusLink] = [:]
    private(set) var focused: Stop?

    init(
        title: String, line: String? = nil, action: String, content: Content = .question, subject: CardSubject,
        fields: [String] = [], openedAt: TimeInterval = ProcessInfo.processInfo.systemUptime,
        onItem: @escaping (PaneCard, Int) -> Void = { _, _ in }, onConfirm: @escaping (PaneCard) -> Void
    ) {
        self.title = title
        self.line = line
        self.action = action
        self.content = content
        self.subject = subject
        self.fields = fields
        self.openedAt = openedAt
        self.onItem = onItem
        self.onConfirm = onConfirm
    }

    var canConfirm: Bool {
        guard !isBusy else { return false }
        return switch content {
        case .question, .recording: true
        case .link: !(fields.first ?? "").trimmingCharacters(in: .whitespaces).isEmpty
        case .location: location != nil
        }
    }

    var location: DeviceLocation? {
        guard content == .location, fields.count == 2 else { return nil }
        return DeviceLocation(latitudeText: fields[0], longitudeText: fields[1])
    }

    /// The card is up. A press from before it is a second click or key meant for what opened it.
    func hasArrived(at time: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        time - openedAt >= Theme.DialogCard.arrival
    }

    // MARK: Focus

    /// In reading order, without what can't be used now.
    var stops: [Stop] {
        guard !isBusy else { return [.cancel] }
        let items =
            switch content {
            case .link(let recent): recent.count
            case .recording: 1
            case .question, .location: 0
            }
        return fields.indices.map(Stop.field) + (0..<items).map(Stop.item) + [.cancel] + (canConfirm ? [.action] : [])
    }

    /// The item the keys are on, so a list that scrolls shows it.
    var focusedItem: Int? { if case .item(let index) = focused { index } else { nil } }

    func link(for stop: Stop) -> FocusLink {
        if let link = links[stop] { return link }
        let link = FocusLink()
        links[stop] = link
        return link
    }

    func focus(_ stop: Stop) {
        focused = stop
        link(for: stop).request()
    }

    /// The keys go to the card: to what had them last, else its field, else its action.
    func takeFocus() { focus(current ?? (fields.isEmpty ? .action : .field(0))) }

    func moveFocus(backwards: Bool) {
        if let next = FocusCycle.next(after: current, in: stops, backwards: backwards) { focus(next) }
    }

    /// A click focuses a field without the card being told.
    func fieldFocused(_ index: Int) { focused = .field(index) }

    private var current: Stop? { focused.flatMap { stops.contains($0) ? $0 : nil } }

    // MARK: Keys

    /// The modifier keys held with a key.
    struct Modifiers: OptionSet {
        let rawValue: Int
        static let shift = Modifiers(rawValue: 1 << 0)
        static let option = Modifiers(rawValue: 1 << 1)
        static let control = Modifiers(rawValue: 1 << 2)
        static let command = Modifiers(rawValue: 1 << 3)

        init(rawValue: Int) { self.rawValue = rawValue }

        init(_ flags: NSEvent.ModifierFlags) {
            self = []
            if flags.contains(.shift) { insert(.shift) }
            if flags.contains(.option) { insert(.option) }
            if flags.contains(.control) { insert(.control) }
            if flags.contains(.command) { insert(.command) }
        }
    }

    /// A key pressed while the card is open. Return must be a fresh press made once the card is
    /// up, never one held since before. So must Space, unless it is typed into a field. Return
    /// and Enter are the card's with any modifier, so none puts a line break in a field; with
    /// none or Option they run the action. Other keys with Command, Option or Control go on to
    /// the menus and the field.
    func handleKey(code: Int, isRepeat: Bool, at time: TimeInterval, modifiers: Modifiers = []) -> KeyResult {
        let isFresh = !isRepeat && hasArrived(at: time)
        let others = modifiers.subtracting(.shift)
        switch code {
        case kVK_Return, kVK_ANSI_KeypadEnter:
            let runs = others.isEmpty || others == .option
            return runs && isFresh && canConfirm ? .confirm : .handled
        case _ where !others.isEmpty:
            return .passed
        case kVK_Escape:
            return isRepeat ? .handled : .cancel
        case kVK_Tab:
            moveFocus(backwards: modifiers.contains(.shift))
            return .handled
        case kVK_Space:
            if case .field = focused { return .passed }
            return isFresh ? .passed : .handled
        default:
            return .passed
        }
    }
}
