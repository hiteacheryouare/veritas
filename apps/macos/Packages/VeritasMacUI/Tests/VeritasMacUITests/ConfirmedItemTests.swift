import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// Asks, then presses the confirm in the real window. The confirm clears the item it
/// was asked about as it closes, before the action's task runs.
@MainActor
@Suite(.serialized, .processGlobals)
struct ConfirmedItemTests {
	private func press(_ ask: String, then confirm: String, in window: TakeoverWindow) async throws {
		try await ConfirmButtonPressTests.press(ask, in: window)
		try #require(await window.until { window.center.entries.count == 1 }, "\(ask) asks first")
		try await ConfirmButtonPressTests.press(confirm, in: window)
		#expect(await window.until { window.center.entries.isEmpty }, "\(confirm) closed the confirm")
	}

	private func waiting(_ workspace: WorkspaceModel) async -> UInt32? {
		try? await workspace.quietly { try await $0.proposalPendingChanges() }
	}

	@Test func dismissAllThenRemoveDoWhatTheyAsked() async throws {
		try await withAllFeaturesBudget { workspace in
			try #require(await workspace.change { try await $0.importProposal(text: try await Self.reply(for: workspace), source: .paste) } != nil)
			let id = try #require(try await workspace.quietly { try await $0.proposals() }?.first?.id)
			let window = TakeoverWindow(size: CGSize(width: 1000, height: 1400)) { MagicMoneyScreen(workspace: workspace) }
			defer { window.close() }
			#expect(await waiting(workspace) == 2)

			try await press("suggestions.dismissAll.\(id)", then: "suggestions.dismissAll.confirm", in: window)
			#expect(await window.until { workspace.overview?.undoName == "Dismiss Suggestions" }, "both were dismissed")
			#expect(await waiting(workspace) == 0)

			try await ConfirmButtonPressTests.press("suggestions.earlier", in: window)
			try await press("suggestions.remove.\(id)", then: "suggestions.remove.confirm", in: window)
			#expect(await window.until { workspace.overview?.undoName == "Remove Suggestion" }, "the reply was removed")
			#expect(try await workspace.quietly { try await $0.proposals() }?.isEmpty == true)
		}
	}

	@Test func deletingASavedMappingDeletesIt() async throws {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), preferences: InMemoryDefaults())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let mapping = CsvMapping(
			delimiter: .comma, hasHeader: true, skipFirst: 0, skipLast: 0, roles: [.date, .payee, .amount],
			dateFormat: .yearMonthDay, decimalMark: .automatic, reverseSigns: false, tagSeparator: .comma, preset: nil
		)
		_ = try await workspace.quietly { try await $0.saveCsvMapping(CsvSaveMappingRequest(replaceId: nil, name: "Weekday bank", file: Data("Date,Payee,Amount".utf8), mapping: mapping, accountId: nil)) }
		let model = CsvMappingsModel(workspace: workspace)
		let window = TakeoverWindow {
			PresentedOnce(size: .medium) { CsvMappingsSheet(model: model) }
		}
		defer { window.close() }
		try #require(await window.until { model.mappings.count == 1 })

		try await ConfirmButtonPressTests.press("csvMappings.delete.Weekday bank", in: window)
		try #require(await window.until { window.center.entries.count == 2 }, "deleting asks first")
		try await ConfirmButtonPressTests.press("csvMappings.delete.confirm", in: window)

		#expect(await window.until { model.mappings.isEmpty }, "the mapping is gone")
	}

	/// `budgeted` is what the AI app says each month has now.
	static func reply(for workspace: WorkspaceModel, expecting budgeted: String? = nil) async throws -> String {
		let expect = budgeted.map { "\"expect\": { \"budgeted\": \"\($0)\" }, " } ?? ""
		let asOf = Date().ISO8601Format()
		let export = try #require(try await workspace.quietly { try await $0.aiSnapshot(aiSnapshotDefaults(), today: WorkspaceModel.today(), asOf: asOf) })
		let snapshot = try #require(try JSONSerialization.jsonObject(with: Data(export.json.utf8)) as? [String: Any])
		let budgetId = try #require(snapshot["budgetId"] as? String)
		let changes = ["321.00", "322.00"].enumerated().map { index, amount in
			"""
			{ "id": "c\(index)", "op": "budget.set", "month": "2026-1\(index + 1)", "category": { "categoryId": "\(TakeoverJourneyTests.groceries)" }, "amount": "\(amount)", \(expect)"reason": "A little more for groceries." }
			"""
		}
		return """
		{ "format": "veritas.proposal", "version": 1, "basedOn": { "budgetId": "\(budgetId)", "asOf": "\(asOf)" }, "title": "Groceries", "changes": [\(changes.joined(separator: ","))] }
		"""
	}
}
