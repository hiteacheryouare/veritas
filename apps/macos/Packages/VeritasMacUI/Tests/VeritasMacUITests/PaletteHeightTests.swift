import AppKit
import SwiftUI
import Testing
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// ⌘K's result list hugs what it found, so one match doesn't sit in a tall
/// empty frame, and a long list stops at its tallest and scrolls.
@MainActor
struct PaletteHeightTests {
	private func height(_ results: [PaletteItem]) -> CGFloat {
		let list = PaletteResults(results: results, format: MoneyFormat(), highlighted: .constant(nil), activate: { _ in })
		return NSHostingController(rootView: list).sizeThatFits(in: CGSize(width: Size.palette, height: 800)).height
	}

	@Test func oneResultTakesOneRow() {
		let items = PaletteIndex(accounts: [], format: MoneyFormat()).items
		#expect(height(Array(items.prefix(1))) == PaletteResults.row + 2 * Spacing.s2)
		#expect(height(Array(items.prefix(3))) == 3 * PaletteResults.row + 2 * Spacing.s2)
	}

	@Test func aLongListStopsAtItsTallest() {
		let items = PaletteIndex(accounts: [], format: MoneyFormat()).items
		#expect(items.count > 12, "enough results to scroll")
		#expect(height(items) == PaletteResults.tallest)
	}
}
