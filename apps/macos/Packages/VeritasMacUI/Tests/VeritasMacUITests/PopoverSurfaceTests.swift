import AppKit
import SwiftUI
import Testing
import VeritasDesign

/// A popover's content sits on solid `surface-raised`, not on the system's glass,
/// so nothing behind it shows through (design/system.md §1 and §3).
@MainActor
@Suite(.serialized, .processGlobals)
struct PopoverSurfaceTests {
	private struct Anchor: View {
		@State private var isShown = false

		var body: some View {
			Text("Anchor")
				.frame(width: 200, height: 100)
				.veritasPopover(isPresented: $isShown, arrowEdge: .bottom) {
					Text("$120.00").padding(Spacing.s6)
				}
				.task { isShown = true }
		}
	}

	private func hostingViews(_ view: NSView) -> [NSView] {
		(String(describing: type(of: view)).hasPrefix("PopoverHostingView") ? [view] : []) + view.subviews.flatMap(hostingViews)
	}

	/// Long because a busy Mac can keep a popover waiting; it returns as soon as the condition holds.
	private func wait(until condition: () -> Bool) async throws {
		let end = ContinuousClock.now + .seconds(60)
		while !condition(), ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(50)) }
	}

	private func offscreenWindow(_ appearance: NSAppearance.Name) -> NSWindow {
		let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 300, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
		window.appearance = NSAppearance(named: appearance)
		window.alphaValue = 0
		window.ignoresMouseEvents = true
		window.isReleasedWhenClosed = false
		return window
	}

	private func bitmap(_ view: NSView) throws -> NSBitmapImageRep {
		let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
		view.cacheDisplay(in: view.bounds, to: bitmap)
		return bitmap
	}

	private func surfaceRaised(in window: NSWindow) throws -> NSColor {
		let swatch = NSHostingView(rootView: Color.surfaceRaised.frame(width: 20, height: 20))
		swatch.frame = NSRect(x: 0, y: 0, width: 20, height: 20)
		window.contentView?.addSubview(swatch)
		defer { swatch.removeFromSuperview() }
		return try #require(try bitmap(swatch).colorAt(x: 10, y: 10))
	}

	@Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
	func aPopoverDrawsOnSurfaceRaised(appearance: NSAppearance.Name) async throws {
		let window = offscreenWindow(appearance)
		window.contentView = NSHostingView(rootView: Anchor())
		window.orderFront(nil)
		defer { window.close() }
		var content: NSView?
		try await wait {
			content = NSApp.windows.lazy.filter { $0 !== window && $0.isVisible && $0.parent === window }.compactMap { $0.contentView?.superview }.flatMap(hostingViews).first
			return content != nil
		}
		let popover = try #require(content, "the popover opened")
		let corner = try #require(try bitmap(popover).colorAt(x: 4, y: 4))
		let raised = try surfaceRaised(in: window)
		#expect(corner.alphaComponent == 1, "solid, not glass: \(corner)")
		#expect(corner == raised, "\(corner) is surface-raised \(raised)")
	}

	/// A note's shape: as wide as its text up to a limit, then wrapping.
	private struct Note: View {
		let text: String

		var body: some View {
			Text(text)
				.frame(maxWidth: 350, alignment: .leading)
				.fixedSize(horizontal: false, vertical: true)
				.padding(Spacing.s3)
		}
	}

	nonisolated static let notes = [
		"Split with Sam for the cabin weekend.",
		"Split with Sam for the cabin weekend, $120.00 each, paid back on Friday after the second trip to the lake and the hardware store."
	]

	/// The register's note, the tag color picker and the tag suggestions are AppKit
	/// popovers; their content fills the popover, the arrow's room included, at the
	/// size the content asks for.
	@Test(arguments: [NSAppearance.Name.aqua, .darkAqua], notes)
	func anAppKitPopoverDrawsOnSurfaceRaised(appearance: NSAppearance.Name, note: String) async throws {
		let window = offscreenWindow(appearance)
		let anchor = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
		window.contentView = anchor
		window.orderFront(nil)
		defer { window.close() }
		let popover = NSPopover.raised { _ in Note(text: note) }
		popover.animates = false
		popover.show(relativeTo: NSRect(x: 100, y: 80, width: 100, height: 40), of: anchor, preferredEdge: .minY)
		defer { popover.close() }
		let content = try #require(popover.contentViewController?.view)
		try await wait { content.window?.isVisible == true }
		try #require(content.window?.isVisible == true, "the popover opened")
		content.layoutSubtreeIfNeeded()
		#expect(popover.hasFullSizeContent)
		let line = NSHostingView(rootView: Text(note).fixedSize()).fittingSize.width
		let idealWidth = min(line, 350) + 2 * Spacing.s3
		let asks = NSHostingController(rootView: Note(text: note)).sizeThatFits(in: CGSize(width: idealWidth, height: .infinity))
		let margin = popover.contentSize - asks
		#expect((0...2 * Spacing.s4).contains(margin.width) && (0...2 * Spacing.s4).contains(margin.height), "the popover is \(popover.contentSize), its content asks for \(asks) and the arrow's room")
		let image = try bitmap(content)
		let raised = try surfaceRaised(in: window)
		let (width, height) = (image.pixelsWide, image.pixelsHigh)
		for (x, y) in [(width / 2, 1), (width / 2, height - 2), (1, height / 2), (width - 2, height / 2)] {
			let color = try #require(image.colorAt(x: x, y: y))
			#expect(color.alphaComponent == 1, "solid, not glass at \(x), \(y): \(color)")
			#expect(color == raised, "\(color) at \(x), \(y) is surface-raised \(raised)")
		}
	}
}

private func - (lhs: NSSize, rhs: NSSize) -> NSSize {
	NSSize(width: lhs.width - rhs.width, height: lhs.height - rhs.height)
}
