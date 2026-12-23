import AppKit
import SwiftUI
import Testing
import VeritasDesign

/// A popover's content sits on solid `surface-raised`, not on the system's glass,
/// so nothing behind it shows through (design/system.md §1 and §3).
@MainActor
@Suite(.serialized)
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

	@Test func aPopoverDrawsOnSurfaceRaised() async throws {
		let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 300, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
		window.appearance = NSAppearance(named: .aqua)
		window.alphaValue = 0
		window.ignoresMouseEvents = true
		window.isReleasedWhenClosed = false
		window.contentView = NSHostingView(rootView: Anchor())
		window.orderFront(nil)
		defer { window.orderOut(nil) }
		var content: NSView?
		for _ in 0..<40 where content == nil {
			try await Task.sleep(for: .milliseconds(50))
			content = NSApp.windows.lazy.filter { $0 !== window }.compactMap { $0.contentView?.superview }.flatMap(hostingViews).first
		}
		let popover = try #require(content, "the popover opened")
		let bitmap = try #require(popover.bitmapImageRepForCachingDisplay(in: popover.bounds))
		popover.cacheDisplay(in: popover.bounds, to: bitmap)
		let corner = try #require(bitmap.colorAt(x: 4, y: 4)?.usingColorSpace(.sRGB))
		var resolved: NSColor?
		NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance { resolved = NSColor(Color.surfaceRaised).usingColorSpace(.sRGB) }
		let raised = try #require(resolved)
		#expect(corner.alphaComponent == 1, "solid, not glass: \(corner)")
		#expect(abs(corner.redComponent - raised.redComponent) < 0.01 && abs(corner.blueComponent - raised.blueComponent) < 0.01, "\(corner) is surface-raised \(raised)")
	}
}
