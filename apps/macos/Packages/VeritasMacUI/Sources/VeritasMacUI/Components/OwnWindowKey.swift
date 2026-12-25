import AppKit
import SwiftUI

extension View {
	/// Runs `action` with this view's own window each time that window becomes key, and once
	/// a turn after the view joins a window that already is. Another window becoming key
	/// never reaches it, so a second window opening can't move this one's focus.
	func onBecomingKey(_ action: @escaping @MainActor (NSWindow) -> Void) -> some View {
		background(OwnWindowKeyReader(action: action))
	}
}

private struct OwnWindowKeyReader: NSViewRepresentable {
	let action: @MainActor (NSWindow) -> Void

	func makeNSView(context: Context) -> OwnWindowKeyWatcher {
		OwnWindowKeyWatcher(action: action)
	}

	func updateNSView(_ view: OwnWindowKeyWatcher, context: Context) {
		view.action = action
	}
}

final class OwnWindowKeyWatcher: NSView {
	var action: @MainActor (NSWindow) -> Void
	private var observer: NSObjectProtocol?

	init(action: @escaping @MainActor (NSWindow) -> Void) {
		self.action = action
		super.init(frame: .zero)
	}

	required init?(coder: NSCoder) { nil }

	isolated deinit {
		observer.map(NotificationCenter.default.removeObserver)
	}

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		observer.map(NotificationCenter.default.removeObserver)
		observer = nil
		guard let window else { return }
		observer = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self] _ in
			MainActor.assumeIsolated { self?.fire() }
		}
		if window.isKeyWindow {
			Task { @MainActor [weak self] in self?.fire() }
		}
	}

	private func fire() {
		guard let window else { return }
		action(window)
	}
}
