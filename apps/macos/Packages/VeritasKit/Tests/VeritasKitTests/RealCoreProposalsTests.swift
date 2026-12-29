import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// Proposals through `ProposalsModel` against the real core, on fixtures/synthetic/all-features.
@MainActor
struct RealCoreProposalsTests {
	typealias F = AllFeatures

	private func budgeted(_ budget: RealBudget) async throws -> Int64 {
		let month = try #require(await budget.workspace.budgetMonth(F.november))
		return try month.row(F.groceries).budgeted
	}

	private func model(_ budget: RealBudget, pasting text: String? = nil) -> (ProposalsModel, RecordingPasteboard) {
		let pasteboard = RecordingPasteboard()
		pasteboard.contents = text
		return (ProposalsModel(workspace: budget.workspace, pasteboard: pasteboard, approvePause: .zero), pasteboard)
	}

	@Test func aPastedProposalBecomesACardThatApprovesIntoTheBudget() async throws {
		try await RealBudget.with { budget in
			let was = try await budgeted(budget)
			let (model, _) = model(budget, pasting: try await budget.proposalText())
			await model.load()
			#expect(model.summaries.isEmpty)

			await model.paste()
			#expect(model.problem == nil)
			#expect(model.summaries.count == 1)
			#expect(model.summaries.first?.source == .paste)
			#expect(budget.workspace.pendingProposalChanges == 1)
			let card = try #require(model.all.first)
			#expect(card.card.status == .ready)
			#expect(model.canApprove(card))
			#expect(!card.card.figures.isEmpty)
			#expect(try await budgeted(budget) == was, "importing changes nothing in the budget")

			await model.approve(card)
			let decided = try #require(model.all.first)
			#expect(decided.card.state == .approved)
			#expect(!model.canApprove(decided))
			#expect(try await budgeted(budget) == 50_000)
			#expect(budget.workspace.pendingProposalChanges == 0)
			#expect(budget.workspace.overview?.undoName == "Approve Suggestion")

			await budget.workspace.undo()
			await model.load()
			#expect(model.all.first?.card.state == .pending)
			#expect(try await budgeted(budget) == was)
		}
	}

	@Test func anOutOfDateCardAsksForASecondClickThenAppliesAnyway() async throws {
		try await RealBudget.with { budget in
			let was = try await budgeted(budget)
			let (model, _) = model(budget, pasting: try await budget.proposalText(expecting: "1.00"))
			await model.paste()
			let card = try #require(model.all.first)
			#expect(model.approveTitle(card) == "Approve")

			await model.approve(card)
			let shown = try #require(model.all.first)
			#expect(!shown.card.stale.isEmpty, "the core says what moved")
			#expect(shown.card.state == .pending)
			#expect(model.approveTitle(shown) == "Approve Anyway")
			#expect(try await budgeted(budget) == was, "the first click changed nothing")

			await model.approve(shown)
			#expect(model.all.first?.card.state == .approved)
			#expect(try await budgeted(budget) == 50_000)
		}
	}

	@Test func aCardThatChangedUnderThePersonIsShownAgainAndNeedsAnotherClick() async throws {
		try await RealBudget.with { budget in
			let (model, _) = model(budget, pasting: try await budget.proposalText())
			await model.paste()
			let card = try #require(model.all.first)

			#expect(await budget.workspace.perform(.setBudget(month: F.november, categoryId: F.groceries, amount: 12_300)))
			await model.approve(card)
			#expect(model.changedNotices[card.id] != nil)
			#expect(model.all.first?.card.state == .pending)
			#expect(try await budgeted(budget) == 12_300, "nothing was applied")

			let fresh = try #require(model.all.first)
			await model.approve(fresh)
			#expect(model.all.first?.card.state == .approved)
			#expect(model.changedNotices[card.id] == nil)
			#expect(try await budgeted(budget) == 50_000)
		}
	}

	@Test func rejectingLeavesTheBudgetAloneAndCanBeUndone() async throws {
		try await RealBudget.with { budget in
			let was = try await budgeted(budget)
			let (model, _) = model(budget, pasting: try await budget.proposalText())
			await model.paste()
			let card = try #require(model.all.first)

			await model.dismiss(card)
			#expect(model.all.first?.card.state == .rejected)
			#expect(budget.workspace.pendingProposalChanges == 0)
			#expect(try await budgeted(budget) == was)
			#expect(budget.workspace.overview?.undoName == "Dismiss Suggestion")

			await budget.workspace.undo()
			await model.load()
			#expect(model.all.first?.card.state == .pending)
		}
	}

	@Test func dismissingAReplysChangesTogetherIsOneStepAndLeavesOtherRepliesWaiting() async throws {
		try await RealBudget.with { budget in
			let (model, _) = model(budget)
			await model.importText(try await budget.proposalText(title: "Older", amount: "400.00"), source: .paste)
			let first = try #require(model.waiting.first)
			await model.importText(try await budget.proposalText(title: "Newer", amount: "500.00"), source: .paste)
			#expect(model.waiting.map(\.summary.title) == ["Newer", "Older"], "both replies are on the page, the newest first")

			model.dismissalRequest = first
			#expect(model.waiting.count == 2, "asking dismisses nothing")
			model.dismissalRequest = nil
			#expect(await model.confirmDismissal(of: first) == 1, "the confirm closes before its action's task runs")
			#expect(model.waiting.map(\.summary.title) == ["Newer"])
			#expect(model.earlier.map(\.summary.title) == ["Older"])
			#expect(budget.workspace.overview?.undoName == "Dismiss Suggestions")

			await budget.workspace.undo()
			await model.load()
			#expect(model.waiting.count == 2)
			#expect(model.earlier.isEmpty)
		}
	}

	@Test func removingAskedFirstThenTakesTheProposalOutAndUndoBringsItBack() async throws {
		try await RealBudget.with { budget in
			let (model, _) = model(budget, pasting: try await budget.proposalText())
			await model.paste()
			let asked = try #require(model.summaries.first)
			model.removalRequest = asked
			#expect(model.summaries.count == 1, "asking removes nothing")

			model.removalRequest = nil
			await model.confirmRemoval(of: asked)
			#expect(model.summaries.isEmpty)
			#expect(model.all.isEmpty)
			#expect(budget.workspace.pendingProposalChanges == 0)
			#expect(model.removalRequest == nil)

			await budget.workspace.undo()
			await model.load()
			#expect(model.summaries.count == 1)
			#expect(budget.workspace.pendingProposalChanges == 1)
		}
	}

	@Test func aRefusedProposalShowsTheCoresMessageAndNoAlert() async throws {
		try await RealBudget.with { budget in
			let (model, _) = model(budget, pasting: "Make groceries bigger please.")
			await model.paste()
			#expect(model.summaries.isEmpty)
			#expect(model.problem?.isEmpty == false)
			#expect(budget.workspace.alert == nil, "a refusal is read beside the button, not in an alert")

			let other = (try await budget.proposalText()).replacingOccurrences(of: "\"budgetId\": \"", with: "\"budgetId\": \"not-")
			await model.importText(other, source: .paste)
			#expect(model.problem == "These suggestions were made for a different budget.")
			#expect(model.summaries.isEmpty)
		}
	}

	@Test func anEmptyClipboardSaysSo() async throws {
		try await RealBudget.with { budget in
			let (model, _) = model(budget)
			await model.paste()
			#expect(model.problem == "There's no text on the clipboard. Copy the AI app's whole reply, then paste it here.")
		}
	}

	@Test func aFileIsReadHereAndImportedAsFromAFile() async throws {
		try await RealBudget.with { budget in
			let (model, _) = model(budget)
			let file = budget.budgets.appending(path: "proposal.md")
			try FileManager.default.createDirectory(at: budget.budgets, withIntermediateDirectories: true)
			try await budget.proposalText().write(to: file, atomically: true, encoding: .utf8)
			await model.importFile(file)
			#expect(model.problem == nil)
			#expect(model.summaries.first?.source == .file)
			#expect(ProposalWords.source(.file) == "From a file")

			await model.importFile(budget.budgets.appending(path: "missing.json"))
			#expect(model.problem == "We couldn't read missing.json as text. Save the reply as a plain text file, and open that instead.")
		}
	}

	@Test func copyingInstructionsPutsTheCoresTextOnThePasteboard() async throws {
		try await RealBudget.with { budget in
			let (model, pasteboard) = model(budget)
			model.copyInstructions()
			#expect(pasteboard.copies == [proposalInstructions()])
		}
	}
}

extension ProposalsModel {
	/// Every card, whichever part of the page it is on.
	var all: [Suggestion] { (waiting + earlier).flatMap(\.suggestions) }
}

extension RealBudget {
	func proposalText(title: String = "Raise groceries", amount: String = "500.00", expecting budgeted: String? = nil) async throws -> String {
		let asOf = ShareWithAIModel.asOf(Date())
		let export = try #require(try await workspace.quietly { try await $0.aiSnapshot(aiSnapshotDefaults(), today: WorkspaceModel.today(), asOf: asOf) })
		let snapshot = try #require(try JSONSerialization.jsonObject(with: Data(export.json.utf8)) as? [String: Any])
		let budgetId = try #require(snapshot["budgetId"] as? String)
		let expect = budgeted.map { ", \"expect\": { \"budgeted\": \"\($0)\" }" } ?? ""
		return """
		Here is what I suggest.
		```json
		{
		  "format": "veritas.proposal", "version": 1,
		  "basedOn": { "budgetId": "\(budgetId)", "asOf": "\(asOf)" },
		  "title": "\(title)",
		  "changes": [
		    { "id": "c1", "op": "budget.set", "month": "2026-11", "category": { "categoryId": "\(AllFeatures.groceries)", "name": "Groceries" }, "amount": "\(amount)"\(expect), "reason": "Groceries ran over." }
		  ]
		}
		```
		"""
	}
}
