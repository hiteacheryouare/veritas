import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// Settings, Number format and the symbol controls through the real core (CLS-12.24): each writes one
/// preference, every figure follows, and each is one named undo step.
@MainActor
struct RealCoreFormatTests {
	@Test func eachControlReformatsEveryAmountAsOneNamedUndoStep() async throws {
		try await RealBudget.with("small") { budget in
			let workspace = budget.workspace
			#expect(await workspace.setCurrency("USD"))
			let usd = workspace.format.currency(123_456)
			#expect(usd == "$1,234.56")

			#expect(await workspace.setNumberFormat(.dotComma))
			#expect(workspace.numberStyle == .dotComma)
			#expect(workspace.format.currency(123_456) == "$1.234,56")
			#expect(workspace.undoMenuTitle == "Undo Change Number Format")

			#expect(await workspace.setNumberFormat(.commaDot))
			#expect(await workspace.setHideFraction(true))
			#expect(workspace.format.currency(123_456) == "$1,235")
			#expect(workspace.undoMenuTitle == "Undo Change Decimal Places")

			#expect(await workspace.setHideFraction(false))
			#expect(await workspace.setSymbolFirst(false))
			#expect(workspace.undoMenuTitle == "Undo Change Symbol Position")
			#expect(await workspace.setSymbolSpace(true))
			#expect(workspace.undoMenuTitle == "Undo Change Symbol Spacing")
			#expect(workspace.format.currency(123_456) == "1,234.56\u{202F}$")
			#expect(workspace.overview?.currencyCode == "USD", "the currency is not one of them")

			for _ in 0..<6 {
				await workspace.undo()
			}
			#expect(workspace.format.currency(123_456) == usd)
			#expect(workspace.undoMenuTitle == "Undo Change Currency")
		}
	}

	@Test func hiddenDecimalsRoundHalfAwayFromZeroAndDropAZeroMinus() async throws {
		try await RealBudget.with("small") { budget in
			let workspace = budget.workspace
			#expect(await workspace.setCurrency("USD"))
			#expect(await workspace.setHideFraction(true))
			#expect(workspace.format.currency(123_450) == "$1,235", "the tie goes up")
			#expect(workspace.format.currency(-123_450) == "\u{2212}$1,235", "and away from zero below it")
			#expect(workspace.format.currency(123_449) == "$1,234")
			#expect(workspace.format.currency(-20) == "$0", "no minus on a zero")
		}
	}

	@Test func aCurrencyWithNoPlacesShowsNoneWhetherHidingIsOnOrOff() async throws {
		try await RealBudget.with("small") { budget in
			let workspace = budget.workspace
			#expect(await workspace.setCurrency("JPY"))
			#expect(workspace.format.currency(150_050) == "\u{a5}1,501")
			#expect(await workspace.setHideFraction(false))
			#expect(workspace.format.currency(150_050) == "\u{a5}1,501", "turning hiding off shows no fraction in yen")

			#expect(await workspace.setCurrency(""))
			#expect(workspace.format.currency(150_050) == "1,500.50", "None has two places")
		}
	}

	@Test func yenThenNoneKeepsHidingUntilItIsTurnedOff() async throws {
		try await RealBudget.with("small") { budget in
			let workspace = budget.workspace
			#expect(await workspace.setCurrency("JPY"))
			#expect(await workspace.setCurrency(""))
			#expect(workspace.format.currency(150_050) == "1,501")
			#expect(await workspace.setHideFraction(false))
			#expect(workspace.format.currency(150_050) == "1,500.50")
		}
	}

	@Test func aCsvExportIsTheSameFileBeforeAndAfterTheControlsChange() async throws {
		try await RealBudget.with("small") { budget in
			let workspace = budget.workspace
			#expect(await workspace.setCurrency("USD"))
			let before = try #require(await workspace.prepareCsvExport())
			#expect(await workspace.setNumberFormat(.dotComma))
			#expect(await workspace.setHideFraction(true))
			#expect(await workspace.setSymbolFirst(false))
			#expect(await workspace.setSymbolSpace(true))
			let after = try #require(await workspace.prepareCsvExport())
			#expect(after.bytes == before.bytes)
		}
	}

	@Test func theValueAlreadyStoredIsNoUndoStep() async throws {
		try await RealBudget.with("small") { budget in
			let workspace = budget.workspace
			#expect(await workspace.setCurrency("USD"))
			#expect(await workspace.setNumberFormat(.commaDot))
			#expect(await workspace.setHideFraction(false))
			#expect(await workspace.setSymbolFirst(true))
			#expect(await workspace.setSymbolSpace(false))
			#expect(workspace.undoMenuTitle == "Undo Change Currency")
		}
	}

	@Test func aLaterCurrencyChoiceOverwritesThem() async throws {
		try await RealBudget.with("small") { budget in
			let workspace = budget.workspace
			#expect(await workspace.setCurrency("USD"))
			#expect(await workspace.setNumberFormat(.apostropheDot))
			#expect(await workspace.setSymbolFirst(false))
			#expect(await workspace.setCurrency("USD"))
			#expect(workspace.format.currency(123_456) == "$1,234.56")
		}
	}
}
