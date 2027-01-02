import AppKit
import SwiftUI
import Testing
@testable import VeritasDesign

/// The undo toast sits over register rows, so it is a solid card: what's under
/// it never shows through its text. Drawn once over black and once over white,
/// an opaque toast looks the same both times.
@MainActor
struct ToastSurfaceTests {
	private func render(over background: Color, after wait: TimeInterval) throws -> NSBitmapImageRep {
		let center = ToastCenter()
		center.show("Deleted the transaction", icon: .deleted) {}
		let size = CGSize(width: 600, height: 200)
		let host = NSHostingView(rootView: ToastOverlay(center: center).background(background).frame(width: size.width, height: size.height))
		host.frame.size = size
		let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.appearance = NSAppearance(named: .aqua)
		window.contentView = host
		defer { window.close() }
		host.layoutSubtreeIfNeeded()
		RunLoop.main.run(until: .now.addingTimeInterval(wait))
		let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
		host.cacheDisplay(in: host.bounds, to: bitmap)
		return bitmap
	}

	/// On a busy Mac the toast takes longer to finish appearing.
	@Test func nothingUnderTheToastShowsThrough() throws {
		var opaque: CGFloat = 0
		for wait in [0.4, 2, 6] where opaque < 120 { opaque = try longestOpaqueRun(after: wait) }
		#expect(opaque >= 120, "the toast is opaque across its width, not \(opaque) pt")
	}

	@Test func aLongMessageWrapsAndTheToastGrowsToHoldIt() throws {
		let short = height(of: "Deleted the transaction")
		let long = height(of: "Deleted 12 transactions and their matching rows in other accounts, including whole splits")
		let longest = height(of: String(repeating: "Deleted the transaction and its matching row in Household savings. ", count: 4))
		#expect(short == Size.controlLarge)
		#expect(long > short && longest > long, "\(short), \(long), \(longest)")
	}

	@Test func aLongMessageStillWrapsInAWideWindow() throws {
		let message = "Deleted 12 transactions and their matching rows in other accounts, including whole splits. Some of this was reconciled, so 3 accounts may no longer match their statements"
		let wide = height(of: message, in: 1_800)
		#expect(wide > Size.controlLarge, "\(wide)")
		#expect(wide == height(of: message, in: 800), "the window's width doesn't change where it wraps")
		#expect(height(of: "Deleted the transaction", in: 1_800) == Size.controlLarge)
	}

	private func height(of message: String, in width: CGFloat = 420) -> CGFloat {
		let center = ToastCenter()
		center.show(message, icon: .deleted) {}
		let host = NSHostingView(rootView: ToastOverlay(center: center).frame(width: width, height: 300))
		host.frame.size = CGSize(width: width, height: 300)
		let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.contentView = host
		defer { window.close() }
		let deadline = Date.now.addingTimeInterval(5)
		repeat {
			host.layoutSubtreeIfNeeded()
			RunLoop.main.run(until: .now.addingTimeInterval(0.05))
		} while center.height == 0 && Date.now < deadline
		return center.height
	}

	private func longestOpaqueRun(after wait: TimeInterval) throws -> CGFloat {
		let black = try render(over: .black, after: wait)
		let white = try render(over: .white, after: wait)
		let scale = CGFloat(black.pixelsWide) / 600
		let middle = Int((200 - Spacing.s5 - Size.controlLarge / 2) * scale)
		var run = 0
		var longest = 0
		for x in 0..<black.pixelsWide {
			let same = black.colorAt(x: x, y: middle) == white.colorAt(x: x, y: middle)
			run = same ? run + 1 : 0
			longest = max(longest, run)
		}
		return CGFloat(longest) / scale
	}
}
