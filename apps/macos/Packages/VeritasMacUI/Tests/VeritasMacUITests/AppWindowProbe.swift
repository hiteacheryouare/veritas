import AppKit
import SwiftUI
import Testing
import VeritasKit
@testable import VeritasMacUI

/// The app's own window on the stub: the real `WorkspaceWindow` in a real
/// `WindowGroup`, invisible, its right edge on its screen's.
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

	init(width: CGFloat, splash: LaunchSplash? = nil) async throws {
		UserDefaults.standard.register(defaults: ["VeritasStub": "open"])
		let stub = StubLaunch.current
		var registered = UserDefaults.standard.volatileDomain(forName: UserDefaults.registrationDomain)
		registered["VeritasStub"] = nil
		UserDefaults.standard.setVolatileDomain(registered, forName: UserDefaults.registrationDomain)
		try #require(stub != nil, "the stub's budget, never the real library")
		let catcher = Catcher()
		let id = "app-window-\(UUID().uuidString)"
		let scene = NSHostingSceneRepresentation {
			WindowGroup(id: id) {
				WorkspaceWindow(splash: splash)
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
		for _ in 0..<300 where Self.splitViews(in: window.contentView).isEmpty {
			try await Task.sleep(for: .milliseconds(10))
		}
		let screen = try #require(window.screen).visibleFrame
		let width = min(width, screen.width)
		let height = min(800, screen.height)
		window.setFrame(NSRect(x: screen.maxX - width, y: screen.maxY - height, width: width, height: height), display: true)
	}

	func close() {
		window.close()
	}

	private static func splitViews(in view: NSView?) -> [NSSplitView] {
		guard let view else { return [] }
		return ((view as? NSSplitView).map { [$0] } ?? []) + view.subviews.flatMap(splitViews)
	}
}
