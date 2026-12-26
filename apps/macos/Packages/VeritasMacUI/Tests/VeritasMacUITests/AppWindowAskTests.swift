import AppKit
import SwiftUI
import Testing
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// Ask in the app's own window: the real `WorkspaceWindow` in a real `WindowGroup`,
/// on the stub, with Ask toggled from the toolbar. The app's launch builds a second
/// reader for AskRoom before the first leaves the window, which the probe's host never does.
@MainActor
@Suite(.serialized, .processGlobals)
struct AppWindowAskTests {
	@Test(arguments: [927.0, 1240.0])
	func closingAskGivesBackWhatOpeningItTookAndTheWindowStaysOnItsScreen(width: Double) async throws {
		let app = try await AppWindowProbe(width: width)
		defer { app.close() }
		#expect(UserDefaults.standard.volatileDomain(forName: UserDefaults.registrationDomain)["VeritasStub"] == nil, "the stub's key stays out of every other suite's defaults")
		let before = try await app.settle()
		let fitsTheSidebar = app.screen.width >= WorkspaceWindow.minimumSize.width + AskRoom.widths.lowerBound
		let besideAsk = fitsTheSidebar ? WorkspaceWindow.minimumSize.width : WorkspaceWindow.minimumSize.width - Size.sidebar
		let needed = besideAsk + min(Size.inspector, app.screen.width - besideAsk)
		app.toggleAsk()
		let opened = try await app.settle()
		#expect(abs(opened.width - max(before.width, needed)) < 0.5, "Ask opened beside the page on screen \(app.screen): \(opened)")
		#expect(opened.maxX <= app.screen.maxX + 0.5 && opened.minX >= app.screen.minX - 0.5, "Ask kept the window on its screen \(app.screen): \(opened)")
		app.toggleAsk()
		let closed = try await app.settle()
		#expect(abs(closed.width - before.width) < 0.5 && abs(closed.minX - before.minX) < 0.5, "closing Ask gave back its width and place, from \(before) to \(closed)")
	}
}

/// The app's own window on the stub, invisible, its right edge on its screen's.
@MainActor
final class AppWindowProbe {
	private final class Catcher {
		var window: NSWindow?
	}

	/// Hides the window before it's first drawn.
	private struct CatchWindow: NSViewRepresentable {
		let catcher: Catcher
		func makeNSView(context: Context) -> NSView { Reader(catcher: catcher) }
		func updateNSView(_ view: NSView, context: Context) {}

		final class Reader: NSView {
			let catcher: Catcher
			init(catcher: Catcher) {
				self.catcher = catcher
				super.init(frame: .zero)
			}
			required init?(coder: NSCoder) { nil }
			override func viewDidMoveToWindow() {
				super.viewDidMoveToWindow()
				guard let window, catcher.window == nil else { return }
				window.alphaValue = 0
				window.ignoresMouseEvents = true
				catcher.window = window
			}
		}
	}

	let window: NSWindow
	let screen: NSRect
	private let toolbar: ToolbarAccessibility

	init(width: CGFloat, splash: LaunchSplash? = nil) async throws {
		UserDefaults.standard.register(defaults: ["VeritasStub": "open"])
		let stub = StubLaunch.current
		var registered = UserDefaults.standard.volatileDomain(forName: UserDefaults.registrationDomain)
		registered["VeritasStub"] = nil
		UserDefaults.standard.setVolatileDomain(registered, forName: UserDefaults.registrationDomain)
		try #require(stub != nil, "the stub's budget, never the real library")
		let catcher = Catcher()
		let id = "app-window-ask-\(UUID().uuidString)"
		let scene = NSHostingSceneRepresentation {
			WindowGroup(id: id) {
				WorkspaceWindow(splash: splash)
					.environment(AssistantSettings())
					.background(CatchWindow(catcher: catcher))
			}
			.defaultSize(width: 1280, height: 800)
		}
		NSApplication.shared.addSceneRepresentation(scene)
		scene.environment.openWindow(id: id)
		for _ in 0..<300 where catcher.window == nil {
			try await Task.sleep(for: .milliseconds(10))
		}
		window = try #require(catcher.window, "the scene opened its window")
		window.isReleasedWhenClosed = false
		for _ in 0..<300 where splitViews(in: window.contentView).count < 2 {
			try await Task.sleep(for: .milliseconds(10))
		}
		screen = try #require(AskRoom.room(of: window))
		let width = min(width, screen.width)
		let height = min(800, screen.height)
		window.setFrame(NSRect(x: screen.maxX - width, y: screen.maxY - height, width: width, height: height), display: true)
		toolbar = ToolbarAccessibility(window: window)
	}

	func close() {
		toolbar.close()
		window.close()
	}

	/// As a click on the toolbar's Ask button does it.
	func toggleAsk() {
		toolbar.press("toolbar.assistant")
	}

	/// The window's frame once it has held still long enough to outlast Ask's slide.
	func settle() async throws -> NSRect {
		var last = window.frame
		var settled = 0
		for _ in 0..<300 where settled < 20 {
			try await Task.sleep(for: .milliseconds(20))
			settled = window.frame == last ? settled + 1 : 0
			last = window.frame
		}
		try #require(settled >= 20, "the window settles: \(last)")
		return last
	}
}

@MainActor
private func splitViews(in view: NSView?) -> [NSSplitView] {
	guard let view else { return [] }
	return ((view as? NSSplitView).map { [$0] } ?? []) + view.subviews.flatMap(splitViews)
}
