import AppKit
import SwiftUI
import Testing
import VeritasKit
import VeritasTestSupport
@testable import VeritasMacUI

/// The whole workspace in an offscreen window, open on the stub budget's Budget page.
@MainActor
final class WorkspaceProbe {
	/// Free of any real screen, so a test's widths don't depend on the Mac running it.
	private final class FixedSizeWindow: NSWindow {
		override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
	}

	let workspace: WorkspaceModel
	let window: NSWindow
	private let suite: String

	init(width: CGFloat) async throws {
		_ = NSApplication.shared
		workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), preferences: InMemoryDefaults())
		workspace.chooseMonthCount(nil)
		await workspace.reopen(document: StubLaunch.budgetDocument)
		workspace.go(to: .screen(.budget))
		suite = TestDefaults.suite("veritas-workspace-probe")
		let defaults = try #require(UserDefaults(suiteName: suite))
		let size = CGSize(width: width, height: 800)
		window = FixedSizeWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
		window.animationBehavior = .none
		window.isReleasedWhenClosed = false
		window.alphaValue = 0
		window.ignoresMouseEvents = true
		let hosting = NSHostingController(rootView: WorkspaceView(model: workspace, tour: GuidedTour(defaults: defaults)))
		hosting.sizingOptions = [.minSize]
		window.contentViewController = hosting
		window.setContentSize(size)
		window.orderFront(nil)
	}

	func close() {
		window.close()
		UserDefaults.standard.removePersistentDomain(forName: suite)
	}

	/// Settled once the window and the months it shows hold still.
	func settle() async throws {
		var last = ""
		var settled = 0
		for _ in 0..<300 where settled < 20 {
			try await Task.sleep(for: .milliseconds(20))
			window.layoutIfNeeded()
			let shown = "\(window.frame.width) \(workspace.fittingMonthCount) \(window.toolbar?.items.count ?? 0)"
			settled = shown == last ? settled + 1 : 0
			last = shown
		}
		try #require(settled >= 20, "the window settles: \(last)")
	}
}
