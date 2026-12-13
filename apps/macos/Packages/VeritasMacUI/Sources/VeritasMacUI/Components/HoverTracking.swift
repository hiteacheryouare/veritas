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
		addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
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
		action?(inside)
	}
}
