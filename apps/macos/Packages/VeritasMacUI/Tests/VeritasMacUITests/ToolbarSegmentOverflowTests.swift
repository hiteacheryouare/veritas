import AppKit
import SwiftUI
import Testing
import VeritasKit
@testable import VeritasMacUI

/// In a window too narrow for a toolbar's segments, the » menu lists every one of them, with the chosen one checked.
@MainActor
@Suite(.serialized, .processGlobals)
struct ToolbarSegmentOverflowTests {
	private final class UnshownToolbarWindow: NSWindow {
		override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
	}

	private func horizons(in window: NSWindow) -> (isShown: Bool, menu: NSMenu)? {
		guard let toolbar = window.toolbar else { return nil }
		let shown = Set((toolbar.visibleItems ?? []).map(\.itemIdentifier))
		for item in toolbar.items {
			guard let entry = item.menuFormRepresentation, entry.title == "Horizon", let menu = entry.submenu else { continue }
			menu.delegate?.menuNeedsUpdate?(menu)
			menu.update()
			return (shown.contains(item.itemIdentifier), menu)
		}
		return nil
	}

	@Test func forecastsHorizonsAreAllInTheMenuAtTheNarrowestWindow() async throws {
		_ = NSApplication.shared
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), preferences: InMemoryDefaults())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		workspace.go(to: .screen(.forecast))
		let size = WorkspaceWindow.minimumSize
		let window = UnshownToolbarWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		let hosting = NSHostingController(rootView: WorkspaceView(model: workspace, tour: GuidedTour(defaults: InMemoryDefaults())))
		hosting.sizingOptions = []
		window.contentViewController = hosting
		window.setContentSize(size)
		defer { window.close() }
		func settle(until done: () -> Bool) async throws -> Bool {
			for _ in 0..<250 {
				window.layoutIfNeeded()
				window.contentView?.superview?.display()
				if done() { return true }
				try await Task.sleep(for: .milliseconds(20))
			}
			return false
		}
		func chosen() -> [String]? { horizons(in: window)?.menu.items.filter { $0.state == .on }.map(\.title) }

		#expect(try await settle { horizons(in: window)?.isShown == false }, "the segments don't fit, so they are in the » menu")
		let menu = try #require(horizons(in: window)).menu
		#expect(menu.items.map(\.title) == ForecastModel.horizons.map { "\($0) months" })
		#expect(chosen() == ["12 months"])

		menu.performActionForItem(at: 0)
		#expect(try await settle { chosen() == ["3 months"] }, "\(chosen() ?? []) is checked")
	}
}
