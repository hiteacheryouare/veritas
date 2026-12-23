import AppKit
import Testing
@testable import VeritasMacUI

/// Veritas opens each budget in its own window, so the system's tab items
/// (Show Tab Bar, Show All Tabs) never reach the View menu.
@MainActor
@Suite(.serialized)
struct WindowTabbingTests {
	@Test func launchingTurnsWindowTabbingOff() {
		let before = NSWindow.allowsAutomaticWindowTabbing
		defer { NSWindow.allowsAutomaticWindowTabbing = before }
		NSWindow.allowsAutomaticWindowTabbing = true

		VeritasAppDelegate().applicationWillFinishLaunching(Notification(name: NSApplication.willFinishLaunchingNotification))

		#expect(!NSWindow.allowsAutomaticWindowTabbing, "AppKit adds no tab items to View")
	}
}
