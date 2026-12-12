import SwiftUI
import Testing
import VeritasCore
import VeritasKit
@testable import VeritasMacUI

/// MIG-1.1: a YNAB import arms the same offer as an Actual import, so its words name neither app.
@MainActor
struct UpgradeOfferCopyTests {
	@Test func theOfferAfterAYnabImportNamesNoSourceApp() async throws {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		let request = YnabRequest(
			files: StubYnab.files, format: NumberFormat(currency: "USD", style: .commaDot, hideDecimals: false), dateOrder: nil, confirmCurrency: false,
			accountTypes: [], income: .unanswered, payment: [], hidden: [], incomeGroupName: nil, incomeCategoryName: nil, today: "2026-11-22"
		)
		await workspace.createYnabBudget(name: "From YNAB", request: request)
		#expect(workspace.phase == .open)
		let model = UpgradeModel(workspace: workspace, offering: true, today: "2026-11-22")
		await model.load()
		#expect(model.step == .offer)
		let text = try DrawnText.texts(in: UpgradeSheet(model: model, format: workspace.format), size: CGSize(width: 560, height: 320)).joined(separator: " ")
		#expect(text.contains(UpgradeWords.offer), "\(text)")
		#expect(!text.contains("Actual"), "\(text)")
		#expect(!text.contains("YNAB"), "\(text)")
	}
}
