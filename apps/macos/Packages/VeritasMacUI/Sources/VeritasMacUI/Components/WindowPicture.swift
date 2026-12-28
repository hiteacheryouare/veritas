import AppKit
import SwiftUI

extension View {
	/// macOS saves a picture of a window to disk to show while the app reopens, and a card's number
	/// can be on screen (docs/finance/wallet.md, WAL-6.2). What the window restores is kept as before.
	func keepsNoWindowPicture() -> some View { background(NoWindowPicture()) }
}

private struct NoWindowPicture: NSViewRepresentable {
	func makeNSView(context: Context) -> NSView { Watcher() }
	func updateNSView(_ view: NSView, context: Context) {}

	private final class Watcher: NSView {
		override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			window?.disableSnapshotRestoration()
		}
	}
}
