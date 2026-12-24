import AppKit
import SwiftUI
import Testing
import VeritasDesign
@testable import VeritasMacUI

/// Available is the budget's last column, so its figure sits at the window's
/// trailing edge. Cover overspending opens from it and stays inside the window
/// rather than hanging past its right edge.
@MainActor
@Suite(.serialized)
struct CoverPopoverPlacementTests {
	private struct TrailingFigure: View {
		@State private var isShown = false

		var body: some View {
			HStack {
				Spacer()
				Text("−$42.00")
					.frame(width: 80, height: Size.control)
					.veritasPopover(isPresented: $isShown, arrowEdge: CoverPopover.arrowEdge) {
						Color.clear.frame(width: CoverPopover.width, height: 160)
					}
			}
			.padding(.trailing, Spacing.s4)
			.frame(maxWidth: .infinity, maxHeight: .infinity)
			.task { isShown = true }
		}
	}

	@Test func coverOverspendingStaysInsideTheWindowFromTheTrailingColumn() async throws {
		let screen = try #require(NSScreen.main).visibleFrame
		let size = CGSize(width: 927, height: 560)
		let origin = CGPoint(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2)
		let window = NSWindow(contentRect: NSRect(origin: origin, size: size), styleMask: [.titled], backing: .buffered, defer: false)
		window.alphaValue = 0
		window.ignoresMouseEvents = true
		window.isReleasedWhenClosed = false
		window.animationBehavior = .none
		window.contentView = NSHostingView(rootView: TrailingFigure())
		window.orderFront(nil)
		defer { window.close() }
		var popover: NSWindow?
		for _ in 0..<60 where popover == nil {
			try await Task.sleep(for: .milliseconds(50))
			popover = NSApp.windows.first { $0 !== window && $0.isVisible && $0.parent === window }
		}
		let shown = try #require(popover, "the popover opened")
		try await Task.sleep(for: .milliseconds(300))
		#expect(shown.frame.maxX <= window.frame.maxX + 0.5, "the popover ends at \(shown.frame.maxX), past the window's right edge at \(window.frame.maxX)")
		#expect(shown.frame.minX >= window.frame.minX - 0.5, "the popover starts at \(shown.frame.minX), before the window's left edge at \(window.frame.minX)")
		shown.close()
	}
}
