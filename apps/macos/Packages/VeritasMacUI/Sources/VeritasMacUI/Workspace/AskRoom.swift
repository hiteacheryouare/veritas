import AppKit
import SwiftUI
import VeritasDesign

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
/// what opening or widening it added. Ask never takes more than the screen
/// leaves beside the page; on a screen too narrow for the sidebar, the page and
/// Ask together, opening Ask hides the sidebar and closing it brings it back.
@MainActor
@Observable
final class AskRoom {
	nonisolated static let widths: ClosedRange<CGFloat> = 260...480

	private(set) var askWidth: CGFloat = 0
	private(set) var limit = AskRoom.widths.upperBound
	/// The split view's sidebar, which WorkspaceView moves to through `Motion.performInAppKit`.
	private(set) var sidebar = NavigationSplitViewVisibility.automatic
	@ObservationIgnored private var hidSidebar = false
	@ObservationIgnored private var sidebarBefore = NavigationSplitViewVisibility.automatic
	@ObservationIgnored private weak var window: NSWindow?
	@ObservationIgnored private weak var reader: NSView?
	@ObservationIgnored private var lastWidth: CGFloat = 0
	@ObservationIgnored private var grown: CGFloat = 0
	@ObservationIgnored private var shifted: CGFloat = 0
	@ObservationIgnored private var observers: [NSObjectProtocol] = []

	private static let withSidebar = WorkspaceWindow.minimumSize.width
	private static let pageOnly = WorkspaceWindow.minimumSize.width - Size.sidebar

	var isSidebarShown: Bool { sidebar != .detailOnly }

	/// The page's minimum, the sidebar's width when it shows, then Ask's.
	var minimumWidth: CGFloat {
		askWidth > 0 && !isSidebarShown ? Self.pageOnly + askWidth : Self.withSidebar + askWidth
	}

	private var besideAsk: CGFloat { isSidebarShown ? Self.withSidebar : Self.pageOnly }

	isolated deinit {
		observers.forEach(NotificationCenter.default.removeObserver)
	}

	/// SwiftUI can build a new reader before the old one leaves the window, so
	/// only the reader that attached the window can take it away.
	func attach(_ window: NSWindow?, from reader: NSView) {
		if window == nil {
			guard reader === self.reader else { return }
		} else {
			self.reader = reader
		}
		guard window !== self.window else { return }
		observers.forEach(NotificationCenter.default.removeObserver)
		observers = []
		self.window = window
		guard let window else { return }
		lastWidth = window.frame.width
		let watch: [(Notification.Name, @MainActor (AskRoom) -> Void)] = [
			(NSWindow.didChangeScreenNotification, { $0.screenChanged() }),
			(NSWindow.didEnterFullScreenNotification, { $0.measureLimit() }),
			(NSWindow.didExitFullScreenNotification, { $0.exitedFullScreen() }),
		]
		observers = watch.map { name, action in
			NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
				MainActor.assumeIsolated { if let self { action(self) } }
			}
		}
		observers.append(NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: nil) { [weak self] _ in
			MainActor.assumeIsolated { self?.windowResized() }
		})
		measureLimit()
	}

	func askChanged(to reported: CGFloat) {
		if reported > 0, askWidth == 0 { hideSidebarIfAskNeedsTheRoom() }
		measureLimit()
		let width = reported > 0 ? min(reported, limit) : 0
		guard width != askWidth else { return }
		if width > 0 {
			askWidth = width
			grow(toFit: width)
			if let window, !window.styleMask.contains(.fullScreen) { keepOnScreen(window) }
		} else {
			closeAsk()
		}
	}

	private func closeAsk() {
		askWidth = 0
		// The window's minimum drops on SwiftUI's next pass; shrinking before it would be undone.
		Task { @MainActor in
			self.giveBack()
			self.bringBackSidebar()
		}
	}

	/// The person showed or hid the sidebar, or a rebuilt workspace's new split view
	/// settled on its own. That stands, so Ask closes, by returning true, when the
	/// sidebar leaves the page no room beside Ask.
	func sidebarChanged(to visibility: NavigationSplitViewVisibility) -> Bool {
		guard visibility != sidebar else { return false }
		sidebar = visibility
		hidSidebar = false
		measureLimit()
		guard askWidth > 0 else { return false }
		if isSidebarShown, !fitsWithSidebar {
			closeAsk()
			return true
		}
		grow(toFit: askWidth)
		return false
	}

	private func hideSidebarIfAskNeedsTheRoom() {
		guard isSidebarShown, !fitsWithSidebar else { return }
		sidebarBefore = sidebar
		sidebar = .detailOnly
		hidSidebar = true
	}

	private func screenChanged() {
		if askWidth > 0 { hideSidebarIfAskNeedsTheRoom() }
		measureLimit()
		guard askWidth > 0 else { return }
		askWidth = min(askWidth, limit)
		grow(toFit: askWidth)
	}

	private func exitedFullScreen() {
		measureLimit()
		if askWidth > 0 { grow(toFit: askWidth) } else { giveBack() }
	}

	/// Where the window may be: its screen's visible frame, or the whole screen in full screen.
	static func room(of window: NSWindow) -> NSRect? {
		if let bounded = window as? ScreenRoom { return bounded.screenRoom }
		guard let screen = window.screen else { return nil }
		return window.styleMask.contains(.fullScreen) ? screen.frame : screen.visibleFrame
	}

	/// Whether the sidebar, the page and Ask at its narrowest fit the screen.
	private var fitsWithSidebar: Bool {
		guard let room = window.flatMap(Self.room) else { return true }
		return room.width >= Self.withSidebar + Self.widths.lowerBound
	}

	/// On a screen with no room for the sidebar beside Ask, Ask opens with the sidebar hidden, so it counts on that room.
	private func measureLimit() {
		guard let room = window.flatMap(Self.room) else { return }
		let beside = isSidebarShown && fitsWithSidebar ? Self.withSidebar : Self.pageOnly
		limit = min(max(room.width - beside, Self.widths.lowerBound), Self.widths.upperBound)
	}

	/// Whoever widened the window while Ask is open, AskRoom or SwiftUI raising its
	/// minimum, it stays on its screen, and the width Ask needed comes back when Ask
	/// closes. A width the person drags to, or more than Ask needed, stays theirs.
	private func windowResized() {
		guard let window else { return }
		defer { lastWidth = window.frame.width }
		guard askWidth > 0, window.frame.width > lastWidth, !window.inLiveResize, !window.styleMask.contains(.fullScreen) else { return }
		grown += max(min(window.frame.width, minimumWidth) - lastWidth, 0)
		keepOnScreen(window)
	}

	private func keepOnScreen(_ window: NSWindow) {
		guard let room = Self.room(of: window), window.frame.maxX > room.maxX else { return }
		let moved = max(min(window.frame.maxX - room.maxX, window.frame.minX - room.minX), 0)
		shifted += moved
		window.setFrameOrigin(NSPoint(x: window.frame.minX - moved, y: window.frame.minY))
	}

	private func grow(toFit ask: CGFloat) {
		guard let window, !window.styleMask.contains(.fullScreen) else { return }
		var frame = window.frame
		let needed = besideAsk + ask
		guard frame.width < needed else { return }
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
		guard askWidth == 0, let window else { return }
		// In full screen there's no frame to give back to; leaving it does that.
		guard !window.styleMask.contains(.fullScreen) else { return }
		defer { grown = 0; shifted = 0 }
		guard grown > 0 else { return }
		var frame = window.frame
		let width = max(Self.withSidebar, frame.width - grown)
		frame.origin.x += min(shifted, frame.width - width)
		frame.size.width = width
		if let room = Self.room(of: window), frame.maxX > room.maxX {
			frame.origin.x = max(room.maxX - frame.width, room.minX)
		}
		window.setFrame(frame, display: true)
	}

	/// Only a sidebar Ask hid, and only if the person left it hidden.
	private func bringBackSidebar() {
		guard askWidth == 0, hidSidebar else { return }
		hidSidebar = false
		if !isSidebarShown { sidebar = sidebarBefore }
		measureLimit()
	}
}

private struct WorkspaceMinimumSize: ViewModifier {
	@State private var room = AskRoom()

	func body(content: Content) -> some View {
		content
			.frame(minWidth: room.minimumWidth, minHeight: WorkspaceWindow.minimumSize.height)
			.background(AskRoomWindowReader(room: room))
			.environment(\.askWidthLimit, room.limit)
			.environment(room)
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
			room.attach(window, from: self)
		}
	}
}
