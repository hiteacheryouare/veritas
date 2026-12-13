import AppKit
import SwiftUI

extension View {
	/// SwiftUI's hover goes quiet inside a `.draggable` view, so anything that is hovered inside a draggable row tracks the pointer with AppKit.
	func trackingHover(_ action: @escaping (Bool) -> Void) -> some View {
		background(HoverTracker(action: action))
	}
}

private struct HoverTracker: NSViewRepresentable {
	let action: (Bool) -> Void

	func makeNSView(context: Context) -> HoverTrackingView {
		let view = HoverTrackingView()
		view.action = action
		return view
	}

	func updateNSView(_ view: HoverTrackingView, context: Context) {
		view.action = action
	}
}

final class HoverTrackingView: NSView {
	var action: ((Bool) -> Void)?
	private var isInside = false

	override func updateTrackingAreas() {
		super.updateTrackingAreas()
		for area in trackingAreas { removeTrackingArea(area) }
		addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp], owner: self))
		// A replaced area sends no exit and a new one no enter, so a view that moved under a still pointer reads where the pointer is.
		// `visibleRect` isn't clipped to the view inside SwiftUI's hosting views, so both use `bounds`.
		guard let window else { return }
		set(bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)))
	}

	override func mouseEntered(with event: NSEvent) { set(true) }
	override func mouseExited(with event: NSEvent) { set(false) }

	override func viewWillMove(toWindow newWindow: NSWindow?) {
		super.viewWillMove(toWindow: newWindow)
		if newWindow == nil { set(false) }
	}

	override func hitTest(_ point: NSPoint) -> NSView? { nil }

	private func set(_ inside: Bool) {
		guard inside != isInside else { return }
		isInside = inside
		// AppKit can call this while SwiftUI is updating views, so the state change waits a turn of the run loop.
		let action = action
		DispatchQueue.main.async { action?(inside) }
	}
}
