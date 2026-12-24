import SwiftUI
import Testing
import VeritasCore
import VeritasKit
@testable import VeritasMacUI

/// VAL-12.6: a valued account's balance is its value, so reconciling it offers
/// Update Value… for a difference instead of an adjustment the core refuses,
/// and says that uncleared transactions can still leave one.
@MainActor
struct ReconcileValuedAccountTests {
	private func bar(for account: String, updateValue: (() -> Void)?) async throws -> [String] {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let model = ReconcileModel(workspace: workspace, accountID: account)
		await model.check(1)
		try #require(model.result.map { $0.difference != 0 } == true, "a difference to fix")
		return try DrawnText.texts(in: ReconcileBar(model: model, format: MoneyFormat(), updateValue: updateValue) {}, size: CGSize(width: 1100, height: 120))
	}

	@Test func aValuedAccountOffersUpdateValueInsteadOfAnAdjustment() async throws {
		let texts = try await bar(for: "brokerage", updateValue: {})
		#expect(texts.contains { $0.contains("Update Value…") }, "\(texts)")
		#expect(!texts.contains { $0.contains("Add Adjustment") }, "\(texts)")
		#expect(texts.contains { $0.contains(ReconcileBar.valueHint) }, "the bar says why a difference can remain: \(texts)")
	}

	@Test func aBudgetAccountStillOffersTheAdjustment() async throws {
		let texts = try await bar(for: "checking", updateValue: nil)
		#expect(texts.contains { $0.contains("Add Adjustment") }, "\(texts)")
		#expect(!texts.contains { $0.contains("Update Value") }, "neither the button nor the hint: \(texts)")
	}
}
