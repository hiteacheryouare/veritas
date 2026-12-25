import AppKit
import Testing
@testable import VeritasMacUI

/// A view hears only its own window becoming key. With two windows open, the
/// second one becoming key used to reach the first window's Budget page, which
/// then took the keys from a field that had them.
@MainActor
struct OwnWindowKeyTests {
	@Test func anotherWindowBecomingKeyDoesntReachThisOne() throws {
		_ = NSApplication.shared
		let own = window()
		let other = window()
		var heard: [NSWindow] = []
		let watcher = OwnWindowKeyWatcher { heard.append($0) }
		own.contentView = watcher

		NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: other)
		#expect(heard.isEmpty, "the other window's key change stays out of this one")

		NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: own)
		#expect(heard.count == 1 && heard.first === own)

		own.contentView = nil
		NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: own)
		#expect(heard.count == 1, "a view that left its window stops listening")
	}

	/// Never ordered in, so nothing reaches the screen and neither window is key.
	private func window() -> NSWindow {
		let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: true)
		window.isReleasedWhenClosed = false
		return window
	}
}
