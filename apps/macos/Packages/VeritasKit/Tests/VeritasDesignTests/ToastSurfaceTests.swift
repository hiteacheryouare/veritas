import AppKit
import SwiftUI
import Testing
@testable import VeritasDesign

/// The undo toast sits over register rows, so it is a solid card: what's under
/// it never shows through its text. Drawn once over black and once over white,
/// an opaque toast looks the same both times.
@MainActor
struct ToastSurfaceTests {
	private func render(over background: Color) throws -> NSBitmapImageRep {
		let center = ToastCenter()
		center.show("Deleted the transaction") {}
		let size = CGSize(width: 600, height: 200)
		let host = NSHostingView(rootView: ToastOverlay(center: center).background(background).frame(width: size.width, height: size.height))
		host.frame.size = size
		let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.appearance = NSAppearance(named: .aqua)
		window.contentView = host
		defer { window.close() }
		host.layoutSubtreeIfNeeded()
		RunLoop.main.run(until: .now.addingTimeInterval(0.4))
		let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
		host.cacheDisplay(in: host.bounds, to: bitmap)
		return bitmap
	}

	@Test func nothingUnderTheToastShowsThrough() throws {
		let black = try render(over: .black)
		let white = try render(over: .white)
		let scale = CGFloat(black.pixelsWide) / 600
		let middle = Int((200 - Spacing.s5 - Size.controlLarge / 2) * scale)
		var run = 0
		var longest = 0
		for x in 0..<black.pixelsWide {
			let same = black.colorAt(x: x, y: middle) == white.colorAt(x: x, y: middle)
			run = same ? run + 1 : 0
			longest = max(longest, run)
		}
		#expect(CGFloat(longest) / scale >= 120, "the toast is opaque across its width, not \(CGFloat(longest) / scale) pt")
	}
}
