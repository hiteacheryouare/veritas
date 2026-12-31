import AppKit
import SwiftUI

/// The window a view sits in, filled in as soon as the view has one.
final class WindowBox {
	weak var window: NSWindow?
}

struct WindowReader: NSViewRepresentable {
	let window: WindowBox

	func makeNSView(context: Context) -> NSView {
		Reader(box: window)
	}

	func updateNSView(_ view: NSView, context: Context) {}

	private final class Reader: NSView {
		let box: WindowBox

		init(box: WindowBox) {
			self.box = box
			super.init(frame: .zero)
		}

		required init?(coder: NSCoder) { nil }

		override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			box.window = window
		}
	}
}
