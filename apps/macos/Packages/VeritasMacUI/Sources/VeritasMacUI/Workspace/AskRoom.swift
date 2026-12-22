import AppKit
import SwiftUI

/// The Ask inspector's width while it's open, 0 while it's closed.
struct InspectorRoomKey: PreferenceKey {
	static let defaultValue: CGFloat = 0

	static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
		value = max(value, nextValue())
	}
}

extension EnvironmentValues {
	/// The widest Ask can be and still leave the window's minimum page beside it on this screen.
	@Entry var askWidthLimit: CGFloat = AskRoom.widths.upperBound
}

/// A window that says where it may be, in place of its screen's visible frame.
@MainActor
protocol ScreenRoom: NSWindow {
	var screenRoom: NSRect? { get }
}

/// Makes room in the window for Ask beside the page. Pages never pass their
/// minimum to the split view (WorkspaceView.detailColumn), so the window's own
/// minimum carries Ask's width. Growing for Ask happens here rather than through
/// that minimum, so the window stays on its screen, and closing Ask gives back
/// what opening or widening it added.
@MainActor
@Observable
final class AskRoom {
	nonisolated static let widths: ClosedRange<CGFloat> = 260...480

	private(set) var askWidth: CGFloat = 0
	private(set) var limit = AskRoom.widths.upperBound
	@ObservationIgnored private weak var window: NSWindow?
	@ObservationIgnored private var grown: CGFloat = 0
	@ObservationIgnored private var shifted: CGFloat = 0
	@ObservationIgnored private var observers: [NSObjectProtocol] = []

	private var minimum: CGFloat { WorkspaceWindow.minimumSize.width }

	func attach(_ window: NSWindow?) {
		guard window !== self.window else { return }
		observers.forEach(NotificationCenter.default.removeObserver)
		self.window = window
		let changes: [Notification.Name] = [NSWindow.didChangeScreenNotification, NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification]
		observers = changes.map { name in
			NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
				MainActor.assumeIsolated { self?.measureLimit() }
			}
		}
		measureLimit()
	}

	func askChanged(to reported: CGFloat) {
		measureLimit()
		let width = reported > 0 ? min(reported, limit) : 0
		guard width != askWidth else { return }
		if width > 0 {
			grow(toFit: width)
			askWidth = width
		} else {
			askWidth = 0
			// The window's minimum drops on SwiftUI's next pass; shrinking before it would be undone.
			Task { @MainActor in self.giveBack() }
		}
	}

	/// Where the window may be: its screen's visible frame, or the whole screen in full screen.
	static func room(of window: NSWindow) -> NSRect? {
		if let bounded = window as? ScreenRoom { return bounded.screenRoom }
		guard let screen = window.screen else { return nil }
		return window.styleMask.contains(.fullScreen) ? screen.frame : screen.visibleFrame
	}

	private func measureLimit() {
		guard let room = window.flatMap(Self.room) else { return }
		limit = min(max(room.width - minimum, Self.widths.lowerBound), Self.widths.upperBound)
	}

	private func grow(toFit ask: CGFloat) {
		guard let window, !window.styleMask.contains(.fullScreen) else { return }
		var frame = window.frame
		let needed = minimum + ask
		guard frame.width < needed else { return }
		grown += needed - frame.width
		frame.size.width = needed
		if let room = Self.room(of: window), frame.maxX > room.maxX {
			let moved = max(min(frame.maxX - room.maxX, frame.minX - room.minX), 0)
			frame.origin.x -= moved
			shifted += moved
		}
		window.setFrame(frame, display: true)
	}

	/// Only what Ask added, so a width the person chose while Ask was open stays theirs.
	private func giveBack() {
		guard askWidth == 0 else { return }
		defer { grown = 0; shifted = 0 }
		guard grown > 0, let window, !window.styleMask.contains(.fullScreen) else { return }
		var frame = window.frame
		let width = max(minimum, frame.width - grown)
		frame.origin.x += min(shifted, frame.width - width)
		frame.size.width = width
		if let room = Self.room(of: window), frame.maxX > room.maxX {
			frame.origin.x = max(room.maxX - frame.width, room.minX)
		}
		window.setFrame(frame, display: true)
	}
}

private struct WorkspaceMinimumSize: ViewModifier {
	@State private var room = AskRoom()

	func body(content: Content) -> some View {
		content
			.frame(minWidth: WorkspaceWindow.minimumSize.width + room.askWidth, minHeight: WorkspaceWindow.minimumSize.height)
			.background(AskRoomWindowReader(room: room))
			.environment(\.askWidthLimit, room.limit)
			.onPreferenceChange(InspectorRoomKey.self) { width in
				Task { @MainActor in room.askChanged(to: width) }
			}
	}
}

extension View {
	/// The outermost minimum is the one SwiftUI gives the window, so this goes on the window's root view.
	func workspaceMinimumSize() -> some View {
		modifier(WorkspaceMinimumSize())
	}
}

private struct AskRoomWindowReader: NSViewRepresentable {
	let room: AskRoom

	func makeNSView(context: Context) -> NSView {
		Reader(room: room)
	}

	func updateNSView(_ view: NSView, context: Context) {}

	private final class Reader: NSView {
		let room: AskRoom

		init(room: AskRoom) {
			self.room = room
			super.init(frame: .zero)
		}

		required init?(coder: NSCoder) { nil }

		override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			room.attach(window)
		}
	}
}
