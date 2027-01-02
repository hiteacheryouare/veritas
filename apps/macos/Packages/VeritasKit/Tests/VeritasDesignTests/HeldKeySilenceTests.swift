import AppKit
import Testing
import VeritasDesign

@MainActor
struct HeldKeySilenceTests {
	private final class CountingWindow: NSWindow {
		var sounds = 0
		override func noResponder(for eventSelector: Selector) { sounds += 1 }
	}

	private func hold(_ characters: String, code: UInt16, in window: NSWindow) throws {
		for press in 0..<10 {
			window.sendEvent(try #require(NSEvent.keyEvent(
				with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
				context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: press > 0, keyCode: code
			)))
		}
	}

	@Test(arguments: [("\u{F701}", 125), ("a", 0), ("\r", 36), ("\u{F710}", 105)] as [(String, UInt16)])
	func aKeyNothingTakesSoundsOnceHoweverLongItsHeld(characters: String, code: UInt16) throws {
		let window = CountingWindow(contentRect: CGRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.makeFirstResponder(nil)
		window.silenceHeldKeys()
		window.silenceHeldKeys()
		try hold(characters, code: code, in: window)
		#expect(window.sounds == 1)
	}
}
