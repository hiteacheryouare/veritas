import AppKit
import Testing
@testable import VeritasDesign

@MainActor
struct OpeningPressTests {
	private func key(at time: TimeInterval, isRepeat: Bool = false) throws -> NSEvent {
		try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: time, windowNumber: 0, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: isRepeat, keyCode: 36))
	}

	private func click(_ count: Int, at time: TimeInterval) throws -> NSEvent {
		try #require(NSEvent.mouseEvent(with: .leftMouseUp, location: .zero, modifierFlags: [], timestamp: time, windowNumber: 0, context: nil, eventNumber: 0, clickCount: count, pressure: 0))
	}

	private func isArriving(_ event: NSEvent?, handledAt now: TimeInterval, shownAt: TimeInterval? = 100, doubleClick: TimeInterval = 0.5) -> Bool {
		var opening = OpeningPress()
		if let shownAt { opening.shown(at: shownAt) }
		return opening.isStillArriving(event, now: now, doubleClick: doubleClick)
	}

	@Test func aSecondReturnThatLandsAsADialogOpensDoesNothing() throws {
		#expect(isArriving(try key(at: 99.9), handledAt: 100.1), "pressed before it opened")
		#expect(isArriving(try key(at: 100.3), handledAt: 100.3))
		#expect(!isArriving(try key(at: 100.6), handledAt: 100.6), "a press of its own")
	}

	@Test func aHeldReturnNeverAnswersHoweverLongItIsHeld() throws {
		for time in stride(from: 100.0, through: 110, by: 0.5) {
			#expect(isArriving(try key(at: time, isRepeat: true), handledAt: time + 0.01))
		}
	}

	@Test func voiceOverCanPressLongAfterTheKeyThatOpenedIt() throws {
		#expect(!isArriving(try key(at: 99.9), handledAt: 102))
		#expect(!isArriving(try key(at: 99.9, isRepeat: true), handledAt: 102))
		#expect(!isArriving(nil, handledAt: 100.1))
	}

	@Test func aSlowDoubleClickSettingWaitsASecondAtMost() throws {
		#expect(isArriving(try key(at: 100.9), handledAt: 100.9, doubleClick: 5))
		#expect(!isArriving(try key(at: 101.1), handledAt: 101.1, doubleClick: 5))
		#expect(isArriving(try click(2, at: 100), handledAt: 102, doubleClick: 5), "a double-click is as slow as the Mac says")
	}

	@Test func aDialogThatNeverSaysItIsShownStillTakesKeys() throws {
		#expect(!isArriving(try key(at: 100), handledAt: 100, shownAt: nil))
		#expect(!isArriving(try key(at: 100, isRepeat: true), handledAt: 100, shownAt: nil))
	}

	@Test func onlyADoubleClicksSecondClickIsHeldBack() throws {
		#expect(isArriving(try click(2, at: 100.1), handledAt: 100.1))
		#expect(!isArriving(try click(1, at: 100.1), handledAt: 100.1))
		#expect(!isArriving(try click(2, at: 100.1), handledAt: 103))
	}

	@Test func showingItAgainDoesNotStartTheWaitOver() throws {
		var opening = OpeningPress()
		opening.shown(at: 100)
		opening.shown(at: 105)
		#expect(!opening.isStillArriving(try key(at: 105.1), now: 105.1, doubleClick: 0.5))
	}
}
