import Foundation
import SwiftUI
import Testing
import VeritasCore
@testable import VeritasKit
@testable import VeritasMacUI

/// A takeover confirm opens when only the model changes, with nothing else in the window re-rendering.
@MainActor
struct PromptPresentationTests {
	@Test func theValueBelowZeroPromptOpensWhenASavedRowAsks() async throws {
		let model = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await model.reopen(document: StubLaunch.budgetDocument)
		let window = TakeoverWindow {
			Text("Register").valueBelowZeroPrompt(model: model)
		}
		defer { window.close() }
		await window.settle()
		#expect(window.center.entries.isEmpty)

		let sale = TransactionDraft(id: "sale", accountId: "brokerage", date: "2028-02-10", amount: -40_000_000, payeeId: nil, payeeName: nil, categoryId: nil, notes: nil, cleared: false, splits: [])
		#expect(await model.perform(.addTransaction(transaction: sale)))
		#expect(model.valuesBelowZero.map(\.accountId) == ["brokerage"])
		#expect(await window.until(10) { window.center.entries.count == 1 }, "the prompt opens")

		model.dismissValueBelowZero()
		#expect(await window.until(10) { window.center.entries.isEmpty }, "and closes")
	}

	@Test func theCopyPromptOpensWhenACopyIsPending() async throws {
		let model = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		let window = TakeoverWindow {
			Text("Budget").offersToOpenCopies(model)
		}
		defer { window.close() }
		await window.settle()
		#expect(window.center.entries.isEmpty)

		model.pendingCopy = PendingCopy(document: URL(filePath: "/tmp/Household copy.veritas"), original: "Household", settings: URL(filePath: "/tmp/Household.veritas"))
		#expect(await window.until(10) { window.center.entries.count == 1 }, "the prompt opens")

		model.pendingCopy = nil
		#expect(await window.until(10) { window.center.entries.isEmpty }, "and closes")
	}
}
