import AppKit
import Carbon.HIToolbox
import Foundation
import PaneCore
import Testing

@testable import Pane

@MainActor
struct PaneCardTests {
    private static let opened: TimeInterval = 100
    /// Well after the card has come in.
    private static let later = opened + Theme.DialogCard.arrival + 1

    private func card(
        _ content: PaneCard.Content = .question, fields: [String] = [], openedAt: TimeInterval = opened,
        onConfirm: @escaping (PaneCard) -> Void = { _ in }
    ) -> PaneCard {
        PaneCard(
            title: "Shut down pixel?", action: "Shut Down", content: content, subject: CardSubject(avdName: nil),
            fields: fields, openedAt: openedAt, onConfirm: onConfirm)
    }

    // MARK: Keys

    @Test func returnRunsTheAction() {
        #expect(card().handleKey(code: kVK_Return, isRepeat: false, at: Self.later) == .confirm)
        #expect(card().handleKey(code: kVK_ANSI_KeypadEnter, isRepeat: false, at: Self.later) == .confirm)
    }

    @Test func heldReturnNeverConfirms() {
        #expect(card().handleKey(code: kVK_Return, isRepeat: true, at: Self.later) == .handled)
    }

    @Test func returnFromBeforeTheCardIsUpNeverConfirms() {
        let card = card()
        #expect(card.handleKey(code: kVK_Return, isRepeat: false, at: Self.opened - 0.1) == .handled)
        #expect(card.handleKey(code: kVK_Return, isRepeat: false, at: Self.opened + 0.1) == .handled)
    }

    /// Space presses the button that has focus, which is the action as the card opens.
    @Test func heldSpaceNeverConfirms() {
        let card = card()
        card.takeFocus()
        #expect(card.handleKey(code: kVK_Space, isRepeat: true, at: Self.later) == .handled)
        #expect(card.handleKey(code: kVK_Space, isRepeat: false, at: Self.opened) == .handled)
        #expect(card.handleKey(code: kVK_Space, isRepeat: false, at: Self.later) == .passed)
    }

    @Test func spaceIsTypedIntoAField() {
        let card = card(.link(recent: []), fields: [""])
        card.takeFocus()
        #expect(card.handleKey(code: kVK_Space, isRepeat: true, at: Self.later) == .passed)
    }

    /// No modifier puts a line break in a field: Return and Enter are always the card's.
    @Test func returnWithModifiersNeverReachesTheField() {
        let card = card(.link(recent: []), fields: ["a://b"])
        card.takeFocus()
        for code in [kVK_Return, kVK_ANSI_KeypadEnter] {
            #expect(card.handleKey(code: code, isRepeat: false, at: Self.later, modifiers: .option) == .confirm)
            #expect(
                card.handleKey(code: code, isRepeat: false, at: Self.later, modifiers: [.option, .shift]) == .confirm)
            #expect(card.handleKey(code: code, isRepeat: false, at: Self.later, modifiers: .control) == .handled)
            #expect(card.handleKey(code: code, isRepeat: false, at: Self.later, modifiers: .command) == .handled)
            #expect(card.handleKey(code: code, isRepeat: true, at: Self.later, modifiers: .option) == .handled)
        }
    }

    @Test func otherKeysWithModifiersGoOn() {
        #expect(card().handleKey(code: kVK_ANSI_L, isRepeat: false, at: Self.later, modifiers: .command) == .passed)
        #expect(card().handleKey(code: kVK_Escape, isRepeat: false, at: Self.later, modifiers: .option) == .passed)
    }

    @Test func escCancelsAtAnyTime() {
        #expect(card().handleKey(code: kVK_Escape, isRepeat: false, at: Self.opened) == .cancel)
        #expect(card().handleKey(code: kVK_Escape, isRepeat: true, at: Self.later) == .handled)
    }

    @Test func returnDoesNothingWhileTheActionIsDimmed() {
        let card = card(.link(recent: []), fields: ["  "])
        #expect(!card.canConfirm)
        #expect(card.handleKey(code: kVK_Return, isRepeat: false, at: Self.later) == .handled)
        card.fields[0] = "splito://friends"
        #expect(card.handleKey(code: kVK_Return, isRepeat: false, at: Self.later) == .confirm)
        card.isBusy = true
        #expect(card.handleKey(code: kVK_Return, isRepeat: false, at: Self.later) == .handled)
        #expect(card.handleKey(code: kVK_Escape, isRepeat: false, at: Self.later) == .cancel)
    }

    @Test func locationNeedsTwoNumbersInRange() {
        #expect(card(.location, fields: ["12.9", "77.5"]).canConfirm)
        #expect(!card(.location, fields: ["12.9", ""]).canConfirm)
        #expect(!card(.location, fields: ["120", "77.5"]).canConfirm)
    }

    // MARK: Focus

    @Test func focusStartsOnTheFieldElseTheAction() {
        let question = card()
        question.takeFocus()
        #expect(question.focused == .action)
        let link = card(.link(recent: ["a://b"]), fields: [""])
        link.takeFocus()
        #expect(link.focused == .field(0))
    }

    @Test func tabStaysInTheCardAndSkipsTheDimmedAction() {
        let card = card(.link(recent: ["a://b"]), fields: [""])
        card.takeFocus()
        var seen: [PaneCard.Stop?] = []
        for _ in 0..<3 {
            #expect(card.handleKey(code: kVK_Tab, isRepeat: false, at: Self.later) == .handled)
            seen.append(card.focused)
        }
        #expect(seen == [.item(0), .cancel, .field(0)])
        card.fields[0] = "a://b"
        _ = card.handleKey(code: kVK_Tab, isRepeat: false, at: Self.later, modifiers: .shift)
        #expect(card.focused == .action)
    }

    // MARK: In the window

    private func controller() -> PaneWindowController {
        PaneWindowController(settings: PaneSettings(defaults: ScratchDefaults.make("PaneCardTests")))
    }

    /// A card about what this window shows, up long enough to take keys.
    private func openCard(on model: PaneModel, onConfirm: @escaping () -> Void = {}) -> PaneCard {
        let card = PaneCard(
            title: "Restart?", action: "Restart", subject: model.cardSubject, openedAt: 0,
            onConfirm: { _ in onConfirm() })
        model.openCard(card)
        return card
    }

    @Test func oneCardAtATime() {
        let model = controller().model
        let first = openCard(on: model)
        _ = openCard(on: model)
        #expect(model.card === first)
    }

    @Test func confirmClosesTheCardAndRunsOnce() {
        let controller = controller()
        var runs = 0
        _ = openCard(on: controller.model) { runs += 1 }
        controller.model.confirmCard()
        controller.model.confirmCard()
        #expect(runs == 1 && controller.model.card == nil)
    }

    @Test func confirmNeverActsOnAnotherEmulator() {
        let controller = controller()
        var runs = 0
        controller.model.openCard(
            PaneCard(
                title: "Shut down gone?", action: "Shut Down", subject: CardSubject(avdName: "gone", pid: 1),
                openedAt: 0, onConfirm: { _ in runs += 1 }))
        controller.model.confirmCard()
        #expect(runs == 0 && controller.model.card == nil)
    }

    @Test func cardClosesByItselfOnceItsEmulatorIsGone() async throws {
        let controller = controller()
        controller.model.openCard(
            PaneCard(
                title: "Shut down gone?", action: "Shut Down", subject: CardSubject(avdName: "gone", pid: 1),
                onConfirm: { _ in }))
        for _ in 0..<100 where controller.model.card != nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(controller.model.card == nil)
    }

    @Test func clickOutsideCancelsOnceTheCardIsUp() {
        let model = controller().model
        let card = openCard(on: model)
        model.clickActivates = true
        model.dimClicked(card)
        #expect(model.card === card)
        model.clickActivates = false
        model.dimClicked(card)
        #expect(model.card == nil)
        let fresh = PaneCard(title: "", action: "", subject: model.cardSubject, onConfirm: { _ in })
        model.openCard(fresh)
        model.dimClicked(fresh)
        #expect(model.card === fresh)
    }

    @Test func filesAreRefusedWhileACardIsOpen() {
        let model = controller().model
        _ = openCard(on: model)
        let file = [URL(filePath: "/tmp/a.apk")]
        #expect(!model.dragChanged(files: file) && model.drop.drag == nil)
        #expect(!model.drop(files: file))
    }

    @Test func menusWaitForTheCard() {
        let controller = controller()
        _ = openCard(on: controller.model)
        controller.toggleMoreMenu()
        controller.showSwitcher()
        #expect(controller.model.menu == nil)
        let action = #selector(PaneWindowController.runDeviceCommand(_:))
        func isEnabled(_ command: DeviceCommand) -> Bool {
            DeviceMenu.validate(
                DeviceMenu.item("", command, target: controller, action: action), model: controller.model)
        }
        for command: DeviceCommand in [.openLink, .exportGIF, .showSwitcher, .restart, .shutDown, .locationCustom] {
            #expect(!isEnabled(command))
        }
        #expect(isEnabled(.settings))
        controller.model.cancelCard()
        #expect(isEnabled(.exportGIF) && isEnabled(.showSwitcher))
    }

    private func key(_ code: Int, isDown: Bool = true, isRepeat: Bool = false) -> NSEvent {
        NSEvent.keyEvent(
            with: isDown ? .keyDown : .keyUp, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil, characters: "\r",
            charactersIgnoringModifiers: "\r", isARepeat: isRepeat, keyCode: UInt16(code))!
    }

    /// Return confirms on the way down. Held on, it must not press Start or reach the device.
    @Test func restOfAPressThatConfirmedIsSwallowed() {
        let controller = controller()
        var leaked: [NSEvent.EventType] = []
        controller.model.screenView.onKey = { event, _ in
            leaked.append(event.type)
            return true
        }
        _ = openCard(on: controller.model)
        controller.window.sendEvent(key(kVK_Return))
        #expect(controller.model.card == nil)
        controller.window.makeFirstResponder(controller.model.screenView)
        controller.window.sendEvent(key(kVK_Return, isRepeat: true))
        controller.window.sendEvent(key(kVK_Return, isDown: false))
        #expect(leaked.isEmpty)
    }
}
