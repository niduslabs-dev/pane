import CoreGraphics
import Testing

@testable import PaneCore

/// Board 30b: when the window changes size.
@Suite struct WindowSizeRuleTests {
    private typealias Activity = WindowSizeRule.Activity

    /// The sizes a window goes through for `activities`.
    private func sizes(openedRunning: Bool, _ activities: [Activity]) -> [WindowSize] {
        var rule = WindowSizeRule(isRunning: openedRunning)
        return activities.map { activity in
            rule.update(activity)
            return rule.size
        }
    }

    @Test func opensFullOnlyWithAnEmulatorRunning() {
        #expect(WindowSizeRule(isRunning: true).size == .full)
        #expect(WindowSizeRule(isRunning: false).size == .small)
    }

    @Test func aStartGrowsOnlyOnceAndroidIsLive() {
        #expect(
            sizes(openedRunning: false, [.stopped, .comingUp, .comingUp, .live]) == [.small, .small, .small, .full])
    }

    @Test func aShutdownShrinksAsItBegins() {
        #expect(sizes(openedRunning: true, [.live, .stopping, .stopped]) == [.full, .small, .small])
    }

    @Test func reconnectingAndRestartingKeepTheFullSize() {
        #expect(sizes(openedRunning: true, [.live, .comingUp, .live]) == [.full, .full, .full])
    }

    @Test func aFailedRestartShrinks() {
        #expect(sizes(openedRunning: true, [.live, .comingUp, .stopped]) == [.full, .full, .small])
    }

    @Test func aFailedStartStaysSmall() {
        #expect(sizes(openedRunning: false, [.comingUp, .stopped]) == [.small, .small])
    }

    @Test func stoppedFromOutsideShrinksOnceItHasGone() {
        #expect(sizes(openedRunning: true, [.live, .comingUp, .stopped]).last == .small)
    }

    @Test func cantConnectGrowsForItsCard() {
        #expect(sizes(openedRunning: false, [.comingUp, .failed]) == [.small, .full])
    }

    @Test func stopOnASlowStartStaysSmall() {
        #expect(sizes(openedRunning: false, [.comingUp, .stopping, .stopped]) == [.small, .small, .small])
    }

    @Test func updateSaysWhetherTheSizeChanged() {
        var rule = WindowSizeRule(isRunning: false)
        let changes = [Activity.comingUp, .live, .live, .stopping, .stopped].map { rule.update($0) }
        #expect(changes == [false, true, false, true, false])
    }
}

/// Board 30b: where the window goes.
@Suite struct WindowSpotTests {
    private let small = CGSize(width: 296, height: 620)
    private let full = CGSize(width: 447, height: 949)
    private let screen = CGRect(x: 0, y: 0, width: 1512, height: 944)

    @Test func bothSizesShareTheCentre() {
        let spot = WindowSpot(centre: CGPoint(x: 700, y: 480))
        for size in [small, full] {
            let frame = spot.frame(size: size, in: nil)
            #expect(frame.midX == 700 && frame.midY == 480)
            #expect(frame.size == size)
        }
    }

    @Test func growingAtAnEdgeShiftsAndShrinkingComesBack() {
        let spot = WindowSpot(centre: CGPoint(x: 160, y: 320))
        let start = spot.frame(size: small, in: screen)
        #expect(start.midX == 160 && start.midY == 320)
        let wide = spot.frame(size: CGSize(width: 600, height: 800), in: screen)
        #expect(wide.minX == 0 && wide.minY == 0)
        #expect(spot.frame(size: small, in: screen) == start)
    }

    @Test func aWindowTallerThanTheScreenKeepsItsTitleBarOnIt() {
        let frame = WindowSpot(centre: CGPoint(x: 700, y: 480)).frame(
            size: CGSize(width: 447, height: 1500), in: screen)
        #expect(frame.maxY == screen.maxY)
    }

    @Test func aSmallWindowLeftPartlyOffTheScreenComesBackExactly() {
        let spot = WindowSpot(frame: CGRect(x: -120, y: 100, width: 296, height: 620))
        #expect(spot.frame(size: small, screens: [screen], staysExact: true).minX == -120)
        // The full window is shifted to fit, and the spot still gives the small one back.
        #expect(spot.frame(size: full, screens: [screen], staysExact: false).minX == 0)
    }

    @Test func aWindowNoScreenShowsIsPulledIn() {
        let spot = WindowSpot(centre: CGPoint(x: 4000, y: 480))
        let frame = spot.frame(size: small, screens: [screen], staysExact: true)
        #expect(frame.maxX == screen.maxX && screen.contains(frame))
        #expect(spot.frame(size: small, screens: [], staysExact: true).midX == 4000)
    }

    @Test func theScreenShowingMostOfTheWindowIsUsed() {
        let second = CGRect(x: 1512, y: 0, width: 1920, height: 1080)
        let spot = WindowSpot(centre: CGPoint(x: 1600, y: 500))
        #expect(spot.frame(size: full, screens: [screen, second], staysExact: false).minX == second.minX)
    }

    /// Sizes chosen one after another at an edge don't add up: each opens around the same spot.
    @Test func chosenSizesAtAnEdgeKeepTheSpot() {
        let spot = WindowSpot(frame: CGRect(x: 1216, y: 32, width: 296, height: 620))
        for size in [full, CGSize(width: 380, height: 800), full] {
            #expect(spot.frame(size: size, screens: [screen], staysExact: false).maxX == screen.maxX)
        }
        #expect(spot.frame(size: small, screens: [screen], staysExact: true).minX == 1216)
    }

    @Test func anOldTopLeftBecomesTheCentreOfThatWindow() {
        let old = CGRect(x: 40, y: -49, width: 447, height: 949)
        let spot = WindowSpot(topLeft: CGPoint(x: 40, y: 900), size: full)
        #expect(spot == WindowSpot(frame: old))
    }
}

/// What a window shows for an AVD it is asked for.
@Suite struct EmulatorRouteTests {
    @Test func aShutdownWinsOverAnEmulatorStillRegistered() {
        #expect(EmulatorRoute(isShuttingDown: true, isRunning: true, isLaunched: true) == .stopping)
        #expect(EmulatorRoute(isShuttingDown: true, isRunning: false, isLaunched: false) == .stopping)
    }

    @Test func runningLaunchedOrNothing() {
        #expect(EmulatorRoute(isShuttingDown: false, isRunning: true, isLaunched: true) == .connect)
        #expect(EmulatorRoute(isShuttingDown: false, isRunning: false, isLaunched: true) == .waitForLaunch)
        #expect(EmulatorRoute(isShuttingDown: false, isRunning: false, isLaunched: false) == .stopped)
    }
}

/// A slow start counts from the press, whatever the window showed in between.
@Suite struct StartPressesTests {
    @Test func countsFromThePress() {
        var presses = StartPresses()
        let press = ContinuousClock.now
        presses.pressed("a", at: press)
        #expect(presses.untilSlow("a", after: .seconds(30), at: press + .seconds(10)) == .seconds(20))
        #expect(presses.untilSlow("a", after: .seconds(30), at: press + .seconds(90)) == .zero)
        #expect(presses.untilSlow("b", after: .seconds(30), at: press) == nil)
    }

    @Test func aNewPressStartsOverAndAnEndedOneStops() {
        var presses = StartPresses()
        let press = ContinuousClock.now
        presses.pressed("a", at: press)
        presses.pressed("a", at: press + .seconds(40))
        #expect(presses.untilSlow("a", after: .seconds(30), at: press + .seconds(50)) == .seconds(20))
        presses.ended("a")
        #expect(presses.untilSlow("a", after: .seconds(30), at: press + .seconds(50)) == nil)
    }
}

/// Board 30: the device's picture in the stopped window (`draw.swift`'s values).
@Suite struct DevicePictureTests {
    private static let buttons = [
        FrameButtonSpec(button: .power, offset: 150, length: 56),
        FrameButtonSpec(button: .volumeUp, offset: 232, length: 46),
        FrameButtonSpec(button: .volumeDown, offset: 278, length: 46),
    ]
    private let box = CGSize(width: 184, height: 192)

    private func picture(_ width: Int, _ height: Int, tablet: Bool = false) -> DevicePicture {
        var spec = DeviceFrameLayoutTests.boardSpec
        spec.buttons = tablet ? Self.buttons.map { $0.placed(on: .top, from: .right) } : Self.buttons
        return DevicePicture(
            spec: spec, deviceSize: PixelSize(width: width, height: height), fitting: box, buttonDepth: 1.5)
    }

    private func isClose(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 0.01 }

    @Test func aPhoneFillsTheHeight() {
        let picture = picture(1080, 2400)
        let scale: CGFloat = 192 / 720
        #expect(isClose(picture.bodySize.height, 192) && isClose(picture.bodySize.width, 335 * scale))
        #expect(isClose(picture.screenRect.minX, 10 * scale) && isClose(picture.screenRect.height, 700 * scale))
        #expect(isClose(picture.bodyRadius, 46 * scale))
        let up = picture.buttons[1].visibleRect
        #expect(isClose(up.minX, picture.bodySize.width) && isClose(up.width, 1.5))
        #expect(isClose(up.minY, 232 * scale) && isClose(up.height, 46 * scale))
    }

    @Test func anOpenFoldableFillsTheWidth() {
        let picture = picture(2076, 2152)
        #expect(isClose(picture.bodySize.width, 184) && picture.bodySize.height < 192)
    }

    @Test func aTabletLiesOnItsSideWithButtonsOnTop() {
        let picture = picture(2560, 1600, tablet: true)
        let scale: CGFloat = 184 / 720
        #expect(isClose(picture.bodySize.width, 184) && isClose(picture.bodySize.height, 457.5 * scale))
        let power = picture.buttons[0].visibleRect
        #expect(isClose(power.maxY, 0) && isClose(power.maxX, 184 - 150 * scale))
    }

    @Test func theDeviceFitsInTheSmallWindowCentred() {
        let size = CGSize(width: 296, height: 620)
        for (width, height) in [(1080, 2400), (2076, 2152), (2560, 1600)] {
            let layout = DeviceFrameLayout.fitted(
                in: size, spec: DeviceFrameLayoutTests.boardSpec, deviceSize: PixelSize(width: width, height: height),
                quadrants: 0)
            #expect(layout.windowContentSize == size)
            #expect(isClose(layout.bodyRect.midX, size.width / 2))
            #expect(CGRect(origin: .zero, size: size).contains(layout.bodyRect))
        }
    }
}
