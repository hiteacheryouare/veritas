import AppKit
import SwiftUI
import Testing
@testable import VeritasDesign

/// The lamp over a card (design/layouts.md §22, Holding the lamp).
@MainActor
struct CardLampTests {
	/// Moving whatever the Mac is set to, since CI's has Reduce Motion on.
	private func lamp(hasOtherForm: Bool = true, reducesMotion: Bool = false) -> CardLamp {
		let lamp = CardLamp(reducesMotion: { reducesMotion })
		if hasOtherForm { lamp.form = CardArtCache.Key(design: "coffee", colorway: 0, isDark: true, width: 64, scale: 1) }
		return lamp
	}

	private func until(_ isTrue: () -> Bool) async throws {
		for _ in 0..<500 where !isTrue() { try await Task.sleep(for: .milliseconds(10)) }
		try #require(isTrue())
	}

	@Test func aShortPressIsAClickAndNeverLightsTheCard() async throws {
		let lamp = lamp()
		lamp.press(at: UnitPoint(x: 0.2, y: 0.5))
		#expect(lamp.isDrawn, "the other form is asked for as the press starts")
		#expect(lamp.release())
		#expect(!lamp.isDrawn)
		try await Task.sleep(for: .seconds(CardLamp.hold * 2))
		#expect(lamp.radius == 0, "the press that ended can't light it later")
	}

	@Test func holdingOpensAPoolUnderThePointerThatStaysOnTheCard() async throws {
		let lamp = lamp()
		lamp.press(at: UnitPoint(x: 0.2, y: 0.5))
		lamp.press(at: UnitPoint(x: 0.6, y: 0.4))
		try await until { lamp.radius > 0 }
		#expect(lamp.radius == CardLamp.pool && lamp.center == UnitPoint(x: 0.6, y: 0.4), "it opens where the pointer is by then")
		lamp.press(at: UnitPoint(x: 1.7, y: -3))
		#expect(lamp.center == UnitPoint(x: 1, y: 0))
		#expect(!lamp.release(), "letting go of the lamp isn't a click")
		#expect(lamp.radius == 0)
	}

	/// A press that ends lets go twice: as the gesture ends, and as its state resets.
	@Test func lettingGoTwiceStillFadesIt() async throws {
		let lamp = CardLamp()
		// A fade only takes time in a view.
		let host = NSHostingView(rootView: CardFace(.design(id: "coffee", colorway: 0), strip: .art, lamp: lamp).frame(width: 64))
		let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 80, height: 60), styleMask: [.borderless], backing: .buffered, defer: false)
		window.contentView = host
		host.layoutSubtreeIfNeeded()
		try await until { lamp.form != nil }
		lamp.press(at: .center)
		try await until { lamp.radius > 0 }
		try await Task.sleep(for: .seconds(Motion.settle.duration))
		lamp.release()
		#expect(!lamp.release() && lamp.isDrawn, "the light is still on its way out")
		try await until { !lamp.isDrawn }
	}

	@Test func aKeyLightsTheWholeCard() async throws {
		let lamp = lamp()
		lamp.press(at: nil)
		try await until { lamp.radius > 0 }
		#expect(lamp.radius == CardLamp.whole && lamp.center == .center)
		lamp.release()
	}

	@Test func leftOnItStaysOnUntilItsTurnedOff() async throws {
		let lamp = lamp()
		lamp.toggle()
		#expect(lamp.isOn)
		try await until { lamp.radius == CardLamp.whole }
		lamp.press(at: UnitPoint(x: 0.1, y: 0.1))
		try await Task.sleep(for: .seconds(CardLamp.hold * 1.5))
		#expect(lamp.radius == CardLamp.whole, "holding does nothing more")
		#expect(lamp.release(), "and the press is still a click")
		#expect(lamp.isDrawn && lamp.radius == CardLamp.whole)
		lamp.toggle()
		#expect(!lamp.isOn && lamp.radius == 0)
	}

	@Test func aPictureHasNoLamp() async throws {
		let lamp = lamp(hasOtherForm: false)
		lamp.toggle()
		#expect(!lamp.isOn)
		lamp.press(at: .center)
		try await Task.sleep(for: .seconds(CardLamp.hold * 1.5))
		#expect(lamp.radius == 0 && lamp.release(), "so a long press is a click too")
	}

	/// The lit part of the whole card has to reach its corners.
	@Test func theWholeLightCoversTheCorners() {
		let corner = hypot(0.5, 0.5 / CardFace.shape)
		#expect(CardLamp.whole * 2 / 3 >= corner)
	}
}
