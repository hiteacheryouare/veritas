import SwiftUI
import Testing
import VeritasCore
import VeritasKit
@testable import VeritasMacUI

/// MIG-1.1: an Actual import and a YNAB import end on the same page, so its words name neither app as where the budget came from.
@MainActor
struct UpgradeOfferCopyTests {
	@Test func thePageAfterAYnabImportNamesNoSourceApp() async throws {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		let request = YnabRequest(
			files: StubYnab.files, format: NumberFormat(currency: "USD", style: .commaDot, hideDecimals: false), dateOrder: nil, confirmCurrency: false,
			accountTypes: [], income: .unanswered, payment: [], hidden: [], incomeGroupName: nil, incomeCategoryName: nil, today: "2026-11-22"
		)
		await workspace.createYnabBudget(name: "From YNAB", request: request)
		#expect(workspace.phase == .open)
		let model = UpgradeModel(workspace: workspace, today: "2026-11-22")
		await model.load()
		let list = VStack { Text(UpgradeWords.title); Text(UpgradeWords.line); UpgradeList(model: model, format: workspace.format) }
		let text = try DrawnText.texts(in: list, size: CGSize(width: 424, height: 1000)).joined(separator: " ")
		#expect(text.contains(UpgradeWords.title), "\(text)")
		#expect(text.contains("Goal of $3,000.00 by Jun 30, 2027"), "\(text)")
		#expect(!text.contains("Actual") && !text.contains("YNAB"), "\(text)")
	}
}
