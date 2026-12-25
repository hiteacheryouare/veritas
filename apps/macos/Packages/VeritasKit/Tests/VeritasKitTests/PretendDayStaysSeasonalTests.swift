import Foundation
import VeritasCore
import XCTest
@testable import VeritasKit

/// "Pretend it's" and `-VeritasPretendDate` move the seasonal layers' clock
/// and nothing else: the budget's today, which bills, the payday check and
/// Wrapped read, and its current month stay on the real date. An XCTestCase,
/// because both settings are process-wide and Swift Testing runs suites side by side.
final class PretendDayStaysSeasonalTests: XCTestCase {
	@MainActor
	func testAPretendDayMovesOnlyTheSeasonalLayers() {
		let real = Date()
		let realDay = CivilDate.text(real)
		let realMonth = CivilDate.month(real, calendar: .current)
		defer {
			AppPreferences.store.removeObject(forKey: PretendDay.storageKey)
			UserDefaults.standard.removeObject(forKey: PretendDay.argumentKey)
		}

		for (pretend, argument) in [(PretendDay.newYearsEve, nil), (.halloween, "2027-01-01"), (.budgetBirthday, "2026-07-04")] {
			AppPreferences.store.set(pretend.rawValue, forKey: PretendDay.storageKey)
			UserDefaults.standard.set(argument, forKey: PretendDay.argumentKey)
			let seasonal = SeasonalState.resolve(budgetAge: nil, defaults: AppPreferences.store, region: "US")
			XCTAssertFalse(seasonal.layers.isEmpty, "\(pretend), \(argument ?? "no argument"): the pretend day shows a layer")

			XCTAssertEqual(WorkspaceModel.today(), realDay, "\(pretend): the budget's today")
			XCTAssertEqual(BudgetScreenModel.currentMonth(), realMonth, "\(pretend): the current month")
		}
	}
}
