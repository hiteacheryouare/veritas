import AppKit
import SwiftUI
import Testing
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// ⌘K's search field sits on solid `surface-raised`, so the To Budget card
/// behind it can't tint what you type (design/system.md §1).
@MainActor
@Suite(.serialized, .processGlobals)
struct PaletteSurfaceTests {
	private static let swatch: CGFloat = 20

	private func drawPalette(over card: Color, in appearance: NSAppearance.Name) throws -> NSBitmapImageRep {
		let palette = CommandPaletteView(index: PaletteIndex(accounts: [], format: MoneyFormat()), format: MoneyFormat(), choose: { _ in }, close: {})
		let host = NSHostingView(rootView: VStack(spacing: 0) {
			palette.background(card)
			Color.surfaceRaised.frame(width: Size.palette, height: Self.swatch)
		})
		host.frame.size = host.fittingSize
		let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		defer { window.close() }
		window.appearance = NSAppearance(named: appearance)
		window.contentView = host
		host.layoutSubtreeIfNeeded()
		let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
		host.cacheDisplay(in: host.bounds, to: bitmap)
		return bitmap
	}

	@Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
	func theFieldIsSolidOverTheToBudgetCard(appearance: NSAppearance.Name) throws {
		for card in [Color.accentFill, .toBudgetOver, .toBudgetDone] {
			let bitmap = try drawPalette(over: card, in: appearance)
			let scale = CGFloat(bitmap.pixelsWide) / Size.palette
			let raised = try #require(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh - Int(Self.swatch / 2 * scale)))
			for point in [CGPoint(x: 8, y: 24), CGPoint(x: 320, y: 24), CGPoint(x: 320, y: 45)] {
				let color = try #require(bitmap.colorAt(x: Int(point.x * scale), y: Int(point.y * scale)))
				#expect(color == raised, "\(color) at \(point) is surface-raised \(raised)")
			}
		}
	}
}
