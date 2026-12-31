import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// Suggestions that share a card (docs/finance/proposals.md PROP-11), against the real core on fixtures/synthetic/all-features.
@MainActor
struct SuggestionGroupTests {
	typealias F = AllFeatures

	/// Three changes for November that nothing is wrong with: more for Groceries, some of Vacation for Dining out, and less for Rent.
	private func opened(_ budget: RealBudget, approvePause: Duration = .zero) async throws -> (model: ProposalsModel, group: SuggestionGroup) {
		let model = ProposalsModel(workspace: budget.workspace, pasteboard: RecordingPasteboard(), approvePause: approvePause)
		let month = try #require(await budget.workspace.budgetMonth(F.november))
		func amount(_ id: String, adding more: Int64) throws -> String {
			let minor = try month.row(id).budgeted + more
			return String(format: "%lld.%02lld", minor / 100, minor % 100)
		}
		let changes: [[String: Any]] = [
			["id": "a", "op": "budget.set", "month": "2026-11", "category": ["categoryId": F.groceries], "amount": try amount(F.groceries, adding: 300), "reason": "Groceries ran over."],
			["id": "b", "op": "budget.move", "month": "2026-11", "from": ["categoryId": F.vacation], "to": ["categoryId": F.diningOut], "amount": "1.00", "reason": "Dining out needs it more."],
			["id": "c", "op": "budget.set", "month": "2026-11", "category": ["categoryId": F.rent], "amount": try amount(F.rent, adding: 200), "reason": "Rent went up."]
		]
		await model.importText(try await budget.reply(changes), source: .paste)
		try #require(model.problem == nil)
		return (model, try group(model))
	}

	private func group(_ model: ProposalsModel) throws -> SuggestionGroup {
		let found = model.items.compactMap { if case .group(let group) = $0 { group } else { nil } }
		#expect(found.count == 1)
		return try #require(found.first)
	}

	private func budgeted(_ budget: RealBudget) async throws -> [Int64] {
		let month = try #require(await budget.workspace.budgetMonth(F.november))
		return try [F.groceries, F.vacation, F.diningOut, F.rent].map { try month.row($0).budgeted }
	}

	private func change(_ id: String, in group: SuggestionGroup) throws -> Suggestion {
		try #require(group.suggestions.first { $0.card.changeId == id })
	}

	@Test func threeCleanChangesShareACardAndOneApproveAppliesThemAsOneStep() async throws {
		try await RealBudget.with { budget in
			let was = try await budgeted(budget)
			let (model, group) = try await opened(budget)
			#expect(model.items.count == 1)
			#expect(group.suggestions.map(\.card.changeId) == ["a", "b", "c"])
			#expect(group.checked.count == 3 && group.isCurrent)
			#expect(group.shown.title == "3 budget changes for November")

			var counted: Int?
			#expect(await model.approve(group.id, having: model.linesToRead) { count, _ in counted = count })
			#expect(counted == 3)
			#expect(try await budgeted(budget) == [was[0] + 300, was[1] - 100, was[2] + 100, was[3] + 200])
			#expect(model.waiting.isEmpty)
			#expect(budget.workspace.overview?.undoName == "Approve Suggestions")

			await budget.workspace.undo()
			await model.load()
			#expect(try await budgeted(budget) == was)
			#expect(try self.group(model).checked.count == 3)
		}
	}

	@Test func whatIsntCheckedKeepsWaitingAndToBudgetFollowsTheRest() async throws {
		try await RealBudget.with { budget in
			let was = try await budgeted(budget)
			let (model, group) = try await opened(budget)
			let all = try #require(group.shown.toBudget.first)
			#expect(all.after == all.before - 500)

			await model.setChecked(false, try change("c", in: group), in: group.id)
			let some = try self.group(model)
			#expect(some.isCurrent && some.checked.map(\.changeId) == ["a", "b"])
			#expect(some.shown.toBudget.first?.after == all.before - 300)
			#expect(some.suggestions == group.suggestions, "a row keeps its own figures")

			await model.load()
			#expect(try self.group(model).checked == some.checked, "reading the page again keeps the check boxes")

			await model.setChecked(false, try change("a", in: group), in: group.id)
			#expect(try self.group(model).shown.toBudget.isEmpty, "the move alone leaves To Budget where it was")
			await model.setChecked(false, try change("b", in: group), in: group.id)
			let none = try self.group(model)
			#expect(none.checked.isEmpty && !model.canApprove(none) && !model.canDismiss(none))

			await model.setChecked(true, try change("a", in: group), in: group.id)
			await model.setChecked(true, try change("b", in: group), in: group.id)
			#expect(await model.approve(group.id, having: model.linesToRead))
			#expect(try await budgeted(budget) == [was[0] + 300, was[1] - 100, was[2] + 100, was[3]])
			#expect(model.items.map(\.id) == [.single(Suggestion.ID(proposalId: group.id.proposalId, changeId: "c"))], "one left is a card of its own")
		}
	}

	@Test func dismissingTakesOnlyTheCheckedOnes() async throws {
		try await RealBudget.with { budget in
			let was = try await budgeted(budget)
			let (model, group) = try await opened(budget)
			await model.setChecked(false, try change("b", in: group), in: group.id)
			#expect(await model.dismiss(group.id))
			#expect(model.waiting.flatMap(\.suggestions).map(\.card.changeId) == ["b"])
			#expect(try await budgeted(budget) == was)
			#expect(budget.workspace.overview?.undoName == "Dismiss Suggestions")
		}
	}

	@Test func aGroupThatMovedUnderThePressAppliesNothingAndSaysSo() async throws {
		try await RealBudget.with { budget in
			let (model, group) = try await opened(budget, approvePause: .milliseconds(200))
			#expect(await budget.workspace.perform(.setBudget(month: F.november, categoryId: F.rent, amount: 100)))
			let now = try await budgeted(budget)

			#expect(await !model.approve(group.id, having: model.linesToRead))
			#expect(try await budgeted(budget) == now)
			#expect(model.groupNotices[group.id]?.contains("didn't approve any") == true)
			#expect(await !model.approve(group.id, having: model.linesToRead), "the card only just changed under the pointer")

			try await Task.sleep(for: .milliseconds(250))
			#expect(await model.approve(group.id, having: model.linesToRead))
			#expect(model.waiting.isEmpty)
		}
	}

	@Test func aPressFromBeforeAWarningAppearedApprovesNothing() async throws {
		try await RealBudget.with { budget in
			let (model, group) = try await opened(budget)
			let read = model.linesToRead
			await model.setChecked(false, try change("a", in: group), in: group.id)
			#expect(await !model.approve(group.id, having: read), "what it would approve now wasn't on screen")
			#expect(model.waiting.flatMap(\.suggestions).count == 3)
		}
	}

	@Test func whatIsSaidAfterACheckChanges() {
		func together(_ after: Int64?, _ warnings: [String] = []) -> String {
			let pairs = after.map { [ProposalToBudget(month: Month(year: 2026, month: 12), before: 0, after: $0, afterTone: .income)] } ?? []
			let group = ProposalGroup(month: Month(year: 2026, month: 12), title: "", changeIds: [], toBudget: pairs, warnings: warnings, details: [], fingerprint: "")
			return MagicMoneyWords.spokenTogether(group, format: MoneyFormat())
		}
		#expect(together(nil) == "To Budget stays the same.")
		#expect(together(15_700, ["It's below zero."]).hasSuffix(", \(MoneyFormat().currency(15_700)). It's below zero."))
		#expect(MagicMoneyWords.toBudget(in: Month(year: 2026, month: 12), today: "2026-12-31") == "To Budget in December")
		#expect(MagicMoneyWords.toBudget(in: Month(year: 2025, month: 12), today: "2026-12-31") == "To Budget in December 2025")
	}

	@Test func anArrowKeySaysWhetherTheChangeIsChecked() {
		#expect(MagicMoneyWords.spoken("Raise it to 5.00.", isChecked: true) == "Raise it to 5.00. Checked.")
		#expect(MagicMoneyWords.spoken("Raise it to 5.00.", isChecked: false) == "Raise it to 5.00. Unchecked.")
	}

	@Test func theButtonsSayHowManyTheyCover() {
		#expect([0, 1, 7].map(MagicMoneyWords.approve) == ["Approve", "Approve 1", "Approve 7"])
		#expect([0, 1, 7].map(MagicMoneyWords.dismiss) == ["Dismiss", "Dismiss 1", "Dismiss 7"])
		#expect(MagicMoneyWords.spokenApprove(7) == "Approve 7 changes")
		#expect(MagicMoneyWords.spokenDismiss(1) == "Dismiss 1 change")
	}
}

extension RealBudget {
	/// A reply an AI app sends back for this budget.
	func reply(_ changes: [[String: Any]]) async throws -> String {
		let asOf = ShareWithAIModel.asOf(Date())
		let export = try #require(try await workspace.quietly { try await $0.aiSnapshot(aiSnapshotDefaults(), today: WorkspaceModel.today(), asOf: asOf) })
		let snapshot = try #require(try JSONSerialization.jsonObject(with: Data(export.json.utf8)) as? [String: Any])
		let reply: [String: Any] = [
			"format": "veritas.proposal", "version": 1, "title": "Make November fit",
			"basedOn": ["budgetId": try #require(snapshot["budgetId"] as? String), "asOf": asOf], "changes": changes
		]
		return String(decoding: try JSONSerialization.data(withJSONObject: reply), as: UTF8.self)
	}
}
