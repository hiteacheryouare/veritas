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
	/// The split view's sidebar, which WorkspaceView binds.
	private(set) var sidebar = NavigationSplitViewVisibility.automatic
	@ObservationIgnored private var hidSidebar = false
	@ObservationIgnored private var sidebarBefore = NavigationSplitViewVisibility.automatic
	@ObservationIgnored private weak var window: NSWindow?
	@ObservationIgnored private var grown: CGFloat = 0
	@ObservationIgnored private var shifted: CGFloat = 0
	@ObservationIgnored private var observers: [NSObjectProtocol] = []
	@ObservationIgnored private var held: NSRect?
	@ObservationIgnored private var holdRelease: Task<Void, Never>?
	@ObservationIgnored private var sidebarWatch: NSKeyValueObservation?
	@ObservationIgnored private weak var sidebarSplitItem: NSSplitViewItem?
	private var sidebarCollapsed: Bool { sidebarSplitItem?.isCollapsed ?? false }

	private static let withSidebar = WorkspaceWindow.minimumSize.width
	private static let pageOnly = WorkspaceWindow.minimumSize.width - Size.sidebar

	var isSidebarShown: Bool { sidebar != .detailOnly }

	/// The page's minimum, the sidebar's width when it shows, then Ask's.
	var minimumWidth: CGFloat {
		askWidth > 0 && !isSidebarShown ? Self.pageOnly + askWidth : Self.withSidebar + askWidth
	}

	private var besideAsk: CGFloat { isSidebarShown ? Self.withSidebar : Self.pageOnly }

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
		observers.append(NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main) { [weak self] _ in
			MainActor.assumeIsolated { self?.windowResized() }
		})
		sidebarWatch = nil
		measureLimit()
		Task { @MainActor in self.watchTheSidebar() }
	}

	func askChanged(to reported: CGFloat) {
		watchTheSidebar()
		if reported > 0, askWidth == 0, isSidebarShown, !fitsWithSidebar {
			sidebarBefore = sidebar
			sidebar = .detailOnly
			hidSidebar = true
		}
		measureLimit()
		let width = reported > 0 ? min(reported, limit) : 0
		guard width != askWidth else { return }
		if width > 0 {
			grow(toFit: width)
			askWidth = width
		} else {
			askWidth = 0
			// The window's minimum drops on SwiftUI's next pass; shrinking before it would be undone.
			Task { @MainActor in
				self.giveBack()
				self.bringBackSidebar()
			}
		}
	}

	/// The person showed or hid the sidebar. Their choice stands, so Ask closes, by
	/// returning true, when the sidebar they showed leaves the page no room beside Ask.
	func personSetSidebar(_ visibility: NavigationSplitViewVisibility) -> Bool {
		guard visibility != sidebar else { return false }
		sidebar = visibility
		hidSidebar = false
		guard askWidth > 0 else { return false }
		if isSidebarShown, !fitsWithSidebar { return true }
		measureLimit()
		grow(toFit: askWidth)
		return false
	}

	/// Showing the sidebar widens the window by the sidebar's width, past its
	/// screen's edge if it must, so for a moment the window keeps its frame and the page gives up that width.
	private func watchTheSidebar() {
		guard sidebarWatch == nil, let item = window?.contentView.flatMap(Self.sidebarItem) else { return }
		sidebarWatch = item.observe(\.isCollapsed, options: [.prior]) { [weak self] _, change in
			let showing = change.isPrior
			MainActor.assumeIsolated {
				if showing, self?.sidebarCollapsed == true { self?.holdFrameWhileTheSidebarShows() }
			}
		}
		sidebarSplitItem = item
	}

	private static func sidebarItem(in view: NSView) -> NSSplitViewItem? {
		if let split = view as? NSSplitView, let controller = split.delegate as? NSSplitViewController,
		   let item = controller.splitViewItems.first(where: { $0.behavior == .sidebar }) {
			return item
		}
		return view.subviews.lazy.compactMap(sidebarItem).first
	}

	private func holdFrameWhileTheSidebarShows() {
		guard let window else { return }
		held = window.frame
		holdRelease?.cancel()
		holdRelease = Task { @MainActor in
			try? await Task.sleep(for: .milliseconds(500))
			guard !Task.isCancelled else { return }
			self.held = nil
		}
	}

	private func windowResized() {
		guard let held, let window, window.frame != held, !window.styleMask.contains(.fullScreen) else { return }
		window.setFrame(held, display: true)
	}

	private func place(_ frame: NSRect) {
		if held != nil { held = frame }
		window?.setFrame(frame, display: true)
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

	private func measureLimit() {
		guard let room = window.flatMap(Self.room) else { return }
		limit = min(max(room.width - besideAsk, Self.widths.lowerBound), Self.widths.upperBound)
	}

	private func grow(toFit ask: CGFloat) {
		guard let window, !window.styleMask.contains(.fullScreen) else { return }
		var frame = window.frame
		let needed = besideAsk + ask
		guard frame.width < needed else { return }
		grown += needed - frame.width
		frame.size.width = needed
		if let room = Self.room(of: window), frame.maxX > room.maxX {
			let moved = max(min(frame.maxX - room.maxX, frame.minX - room.minX), 0)
			frame.origin.x -= moved
			shifted += moved
		}
		place(frame)
	}

	/// Only what Ask added, so a width the person chose while Ask was open stays theirs.
	private func giveBack() {
		guard askWidth == 0 else { return }
		defer { grown = 0; shifted = 0 }
		guard grown > 0, let window, !window.styleMask.contains(.fullScreen) else { return }
		var frame = window.frame
		let width = max(Self.withSidebar, frame.width - grown)
		frame.origin.x += min(shifted, frame.width - width)
		frame.size.width = width
		if let room = Self.room(of: window), frame.maxX > room.maxX {
			frame.origin.x = max(room.maxX - frame.width, room.minX)
		}
		place(frame)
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
			room.attach(window)
		}
	}
}
