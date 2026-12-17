import CoreGraphics
import Testing

@testable import PaneCore

struct CardRulesTests {
    // MARK: What the card is about

    private let shown = CardSubject(avdName: "pixel", pid: 10)

    @Test func cardStaysWhileItsEmulatorIsShown() {
        #expect(shown.isShown(by: CardSubject(avdName: "pixel", pid: 10)))
    }

    @Test func cardGoesWithItsEmulator() {
        #expect(!shown.isShown(by: CardSubject(avdName: "pixel")))
        #expect(!shown.isShown(by: CardSubject(avdName: "tablet", pid: 11)))
        // The same AVD, started again.
        #expect(!shown.isShown(by: CardSubject(avdName: "pixel", pid: 12)))
    }

    @Test func cardAboutNoEmulatorOnlyFollowsTheWindow() {
        let export = CardSubject(avdName: "pixel")
        #expect(export.isShown(by: CardSubject(avdName: "pixel", pid: 10)))
        #expect(!export.isShown(by: CardSubject(avdName: "tablet")))
    }

    @Test func cardAboutABlockedStartGoesWhenThatEmulatorEnds() {
        let old = EmulatorProcess(pid: 10, startSeconds: 1, startMicroseconds: 0)
        let reused = EmulatorProcess(pid: 10, startSeconds: 2, startMicroseconds: 0)
        let card = CardSubject(avdName: "pixel", occupant: old)
        #expect(card.isShown(by: CardSubject(avdName: "pixel", occupant: old)))
        #expect(!card.isShown(by: CardSubject(avdName: "pixel", occupant: reused)))
        #expect(!card.isShown(by: CardSubject(avdName: "pixel")))
    }

    // MARK: Where it sits

    private func placement(_ width: CGFloat, _ height: CGFloat, lift: CGFloat = 84) -> CardPlacement {
        CardPlacement(window: CGSize(width: width, height: height), maxWidth: 320, margin: 12, top: 52, lift: lift)
    }

    @Test func fullWindow() {
        #expect(placement(447, 949).frame(height: 115) == CGRect(x: 63.5, y: 750, width: 320, height: 115))
    }

    @Test func smallWindow() {
        #expect(placement(296, 620, lift: 0).frame(height: 115) == CGRect(x: 12, y: 493, width: 272, height: 115))
    }

    @Test func tallCardGivesUpItsLiftBeforeItScrolls() {
        let sideways = placement(428, 288)
        #expect(sideways.frame(height: 190).maxY == 242)
        #expect(sideways.frame(height: 400) == CGRect(x: 54, y: 52, width: 320, height: 224))
    }

    @Test(arguments: [
        (270 as CGFloat, 560 as CGFloat), (296, 620), (428, 288), (447, 949), (514, 326), (900, 506), (2000, 1200),
    ])
    func staysInsideTheWindow(width: CGFloat, height: CGFloat) {
        for lift in [0.0, 40, 84] {
            for card in stride(from: 80.0, through: 700, by: 31) {
                let frame = placement(width, height, lift: lift).frame(height: card)
                #expect(frame.minX >= 12 && frame.maxX <= width - 12)
                #expect(frame.minY >= 52 && frame.maxY <= height - 12)
                #expect(frame.midX == width / 2)
            }
        }
    }

    // MARK: Tab

    @Test func tabGoesRound() {
        let stops = ["field", "cancel", "open"]
        #expect(FocusCycle.next(after: "field", in: stops) == "cancel")
        #expect(FocusCycle.next(after: "open", in: stops) == "field")
        #expect(FocusCycle.next(after: "field", in: stops, backwards: true) == "open")
        #expect(FocusCycle.next(after: nil, in: stops) == "field")
        #expect(FocusCycle.next(after: nil, in: stops, backwards: true) == "open")
        #expect(FocusCycle.next(after: "gone", in: stops) == "field")
        #expect(FocusCycle.next(after: nil, in: [String]()) == nil)
    }

    @Test func longNameGivesWayInItsMiddle() {
        #expect(ShortenedName.candidates("abcdefg") == ["abcdefg", "abc…efg", "abc…fg", "ab…fg"])
        #expect(ShortenedName.candidates("abcd") == ["abcd"])
    }
}
