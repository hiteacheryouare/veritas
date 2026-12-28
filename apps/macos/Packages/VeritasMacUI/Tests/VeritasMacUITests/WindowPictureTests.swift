import AppKit
import SwiftUI
import Testing
@testable import VeritasMacUI

/// WAL-6.2: macOS saves no picture of a window that can show a card's number.
@MainActor
struct WindowPictureTests {
	private final class Window: NSWindow {
		private(set) var keepsPicture = true
		override func disableSnapshotRestoration() {
			super.disableSnapshotRestoration()
			keepsPicture = false
		}
	}

	@Test func theWindowKeepsNoPictureAndStillRestores() {
		_ = NSApplication.shared
		let window = Window(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: true)
		window.isReleasedWhenClosed = false
		let restores = window.isRestorable
		let host = NSHostingView(rootView: Color.clear.keepsNoWindowPicture())
		window.contentView = host
		host.layoutSubtreeIfNeeded()
		#expect(!window.keepsPicture)
		#expect(window.isRestorable == restores, "the budget and the page still come back")
	}
}
