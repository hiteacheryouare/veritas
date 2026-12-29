import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// Differentiate Without Color, switched with the override a test can set.
@MainActor
@Suite(.processGlobals)
struct WithoutColorTests {
	@Test func expensesAreOutlinedOnlyWithTheSettingOn() {
		#expect(BarFill.expenses(withoutColor: false).fill == .solid)
		guard case .outlined = BarFill.expenses(withoutColor: true).fill else {
			Issue.record("with the setting on, expenses are a soft bar inside an edge")
			return
		}
	}

	@Test func aSelectedRowLooksAsItDidWithTheSettingOff() throws {
		let row = Text("Groceries").frame(width: 160, height: 28).background(Color.accentSoft)
		// After other suites, the first picture this process draws can come out a few pixels different, so one is thrown away.
		_ = try pixels(row)
		let before = try pixels(row)
		let off = try pixels(row.selectionOutline(true).environment(\.withoutColorOverride, false))
		let on = try pixels(row.selectionOutline(true).environment(\.withoutColorOverride, true))
		#expect(off == before)
		#expect(on != before, "the ring goes round the selected row")
	}

	@Test func anUnselectedRowHasNoRingEvenWithTheSettingOn() throws {
		let row = Text("Groceries").frame(width: 160, height: 28)
		#expect(try pixels(row.selectionOutline(false).environment(\.withoutColorOverride, true)) == pixels(row))
	}

	private func pixels(_ view: some View) throws -> Data {
		let renderer = ImageRenderer(content: view.environment(\.colorScheme, .light))
		renderer.scale = 2
		let image = try #require(renderer.nsImage)
		let bitmap = try #require(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
		return try #require(bitmap.representation(using: .png, properties: [:]))
	}
}
