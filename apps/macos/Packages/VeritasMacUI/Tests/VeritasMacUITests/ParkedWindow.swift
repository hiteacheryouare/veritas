import AppKit

/// A window that is really ordered in, far off every screen, and never becomes key or main or
/// activates the app. SwiftUI builds a list's table again when its window is ordered in, which a
/// window that is never shown doesn't do. It counts as key, so a focused table draws its emphasized
/// highlight. Borderless: a titled window lays its list out again as it is ordered in, which hides
/// a table that comes up with its highlight on.
@MainActor
final class ParkedWindow: NSWindow {
	static let origin = NSPoint(x: -9000, y: -9000)

	override var canBecomeKey: Bool { false }
	override var canBecomeMain: Bool { false }
	override var isKeyWindow: Bool { true }
	override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

	/// Moves `host` out of its window into a parked one and orders that in.
	static func park(_ host: NSView, appearance: NSAppearance.Name) -> ParkedWindow {
		host.window?.contentView = nil
		let window = ParkedWindow(contentRect: CGRect(origin: .zero, size: host.frame.size), styleMask: [.borderless], backing: .buffered, defer: false)
		window.animationBehavior = .none
		window.isReleasedWhenClosed = false
		window.appearance = NSAppearance(named: appearance)
		window.contentView = host
		window.setFrameOrigin(origin)
		window.orderFrontRegardless()
		return window
	}

	func remove() {
		orderOut(nil)
		contentView = nil
		close()
	}
}
