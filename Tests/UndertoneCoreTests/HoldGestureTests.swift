import Testing
@testable import UndertoneCore

@Suite struct HoldGestureTests {
    @Test func holdThenReleaseFinishes() {
        var g = HoldGesture()
        #expect(g.handle(.fnDown(0)) == [.start])
        #expect(g.isOpen)
        #expect(g.handle(.fnUp(1.2)) == [.finish])
        #expect(g.phase == .idle)
    }

    @Test func loneTapIsDroppedWhenItExpires() {
        var g = HoldGesture()
        #expect(g.handle(.fnDown(0)) == [.start])
        #expect(g.handle(.fnUp(0.1)) == [])
        #expect(g.handle(.tick(0.3)) == [])
        #expect(g.handle(.tick(0.6)) == [.cancel])
        #expect(g.phase == .idle)
    }

    @Test func doubleTapGoesHandsFreeAndTheNextPressFinishes() {
        var g = HoldGesture()
        #expect(g.handle(.fnDown(0)) == [.start])
        #expect(g.handle(.fnUp(0.1)) == [])
        #expect(g.handle(.fnDown(0.3)) == [])
        #expect(g.phase == .handsFree)
        #expect(g.handle(.fnUp(0.4)) == [])
        #expect(g.handle(.tick(5)) == [])
        #expect(g.handle(.otherKey) == [])
        #expect(g.handle(.fnDown(20)) == [.finish])
        #expect(g.handle(.fnUp(20.1)) == [])
        #expect(g.phase == .idle)
    }

    @Test func fnAsAModifierCancels() {
        var g = HoldGesture()
        _ = g.handle(.fnDown(0))
        #expect(g.handle(.otherKey) == [.cancel])
        // Its release then means nothing.
        #expect(g.handle(.fnUp(1)) == [])
        #expect(g.phase == .idle)
    }

    @Test func escapeCancelsHandsFree() {
        var g = HoldGesture()
        _ = g.handle(.fnDown(0))
        _ = g.handle(.fnUp(0.1))
        _ = g.handle(.fnDown(0.2))
        #expect(g.handle(.escape) == [.cancel])
        #expect(g.phase == .idle)
    }

    @Test func aLatePressAfterAnUnexpiredTapStartsAgain() {
        var g = HoldGesture()
        _ = g.handle(.fnDown(0))
        _ = g.handle(.fnUp(0.1))
        #expect(g.handle(.fnDown(2)) == [.cancel, .start])
        #expect(g.handle(.fnUp(3)) == [.finish])
    }

    @Test func aClickGoesHandsFreeAndAnotherFinishes() {
        var g = HoldGesture()
        #expect(g.handle(.click) == [.start])
        #expect(g.phase == .handsFree)
        #expect(g.handle(.click) == [.finish])
        #expect(g.phase == .idle)
    }

    @Test func fnFinishesWhatAClickStarted() {
        var g = HoldGesture()
        _ = g.handle(.click)
        #expect(g.handle(.fnDown(1)) == [.finish])
        #expect(g.handle(.fnUp(1.1)) == [])
        #expect(g.phase == .idle)
    }

    @Test func aClickWhileFnIsHeldDoesNothing() {
        var g = HoldGesture()
        _ = g.handle(.fnDown(0))
        #expect(g.handle(.click) == [])
        #expect(g.handle(.fnUp(1)) == [.finish])
    }

    @Test func resetForgetsAFailedStart() {
        var g = HoldGesture()
        _ = g.handle(.fnDown(0))
        g.reset()
        #expect(g.handle(.fnUp(1)) == [])
        #expect(g.phase == .idle)
    }
}
