import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// Settings, Currency through the real core (CLS-12.23, #202): a budget with
/// no currency picks one, and everything that formats money follows.
@MainActor
struct RealCoreCurrencyTests {
	@Test func aChosenCurrencyReformatsEveryAmountUnblocksOFXAndUndoesInOneStep() async throws {
		try await RealBudget.with("small") { budget in
			let workspace = budget.workspace
			#expect(workspace.overview?.currencyCode == nil)
			#expect(workspace.format.currencySymbol.isEmpty)
			#expect(await workspace.prepareOfxExport() == nil)
			workspace.alert = nil
			let none = workspace.format.currency(123_456)

			#expect(await workspace.setCurrency("EUR"))
			#expect(workspace.overview?.currencyCode == "EUR")
			#expect(workspace.format.currencySymbol == "\u{20AC}")
			#expect(!workspace.format.symbolFirst)
			#expect(workspace.format.decimalSeparator == ",")
			#expect(workspace.format.currency(123_456).contains("1.234,56"), Comment(rawValue: workspace.format.currency(123_456)))
			#expect(workspace.undoMenuTitle == "Undo Change Currency")
			#expect(await workspace.prepareOfxExport() != nil)
			#expect(workspace.alert == nil)

			#expect(await workspace.setCurrency("JPY"))
			#expect(workspace.format.hidesDecimals)
			#expect(workspace.format.currency(123_456).contains("1,235"), Comment(rawValue: workspace.format.currency(123_456)))

			await workspace.undo()
			await workspace.undo()
			#expect(workspace.overview?.currencyCode == nil)
			#expect(workspace.format.currency(123_456) == none)
			#expect(await workspace.prepareOfxExport() == nil)
		}
	}

	@Test func anUnknownCodeIsRefusedAndChangesNothing() async throws {
		try await RealBudget.with("small") { budget in
			let workspace = budget.workspace
			#expect(await workspace.setCurrency("XXX") == false)
			#expect(workspace.alert != nil)
			#expect(workspace.overview?.currencyCode == nil)
		}
	}

	@Test func settingsListsActualsCurrenciesByCodeAndName() async throws {
		try await RealBudget.with("small") { budget in
			let options = await budget.workspace.currencyOptions()
			#expect(options.first { $0.code == "USD" }?.menuTitle == "USD - US Dollar ($)")
			#expect(options.first { $0.code.isEmpty }?.menuTitle == "None")
		}
	}
}
