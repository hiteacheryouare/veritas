import AppKit
import SwiftUI
import Testing
import VeritasCore
@testable import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// Approving a Suggestion on the real core (fixtures/synthetic/all-features): the
/// approval offers the undo toast, the toast's Undo takes back exactly that approval
/// and nothing the person did before, it lands where ⌘Z lands, and an approve that
/// wrote nothing offers no toast.
///
/// SwiftUI builds no accessibility tree in a test process, so the card's button can't be
/// pressed here; `approve(_:on:)` runs the button's action (MagicMoneyScreen's `approve`).
/// SuggestionsJourneyTests presses the real button.
@MainActor
@Suite(.serialized)
struct SuggestionUndoToastTests {
	typealias J = TakeoverJourneyTests
	static let november = Month(year: 2026, month: 11)

	struct Budget: Equatable {
		let novemberGroceries: Int64?
		let octoberGroceries: Int64?
		let pending: Int
		let cardState: ProposalChangeState?
		let undoName: String?
	}

	@Test(arguments: [true, false])
	func theToastsUndoTakesBackOnlyTheApprovalAndMatchesCommandZ(viaToast: Bool) async throws {
		try await withAllFeaturesBudget { workspace in
			try #require(await workspace.perform(.setBudget(month: J.october, categoryId: J.groceries, amount: 22_200)), "the person's own change, made first")
			try await importSuggestion(workspace, try await proposalText(workspace))
			let before = await state(workspace)
			let steps = workspace.stepCount
			let toasts = ToastCenter.held()

			await approve(workspace, toasts)

			#expect(toasts.current != nil, "approving offers Undo")
			#expect(toasts.current?.message == "Changed the budgeted amount")
			#expect(workspace.stepCount == steps + 1, "approving is one step")
			let approved = await state(workspace)
			#expect(approved.novemberGroceries == 50_000)
			#expect(approved.undoName == "Approve Suggestion")
			#expect(approved.cardState == .approved)
			#expect(approved.pending == before.pending - 1)

			if viaToast {
				async let first: Void = toasts.undoCurrent()
				async let second: Void = toasts.undoCurrent()
				_ = await (first, second)
			} else {
				await workspace.undo()
				toasts.clear(unlessTagged: workspace.stepCount)
				#expect(toasts.current == nil, "⌘Z retires the toast, as WorkspaceView does on a new step")
				await toasts.undoCurrent()
			}

			let path = viaToast ? "the toast's Undo, pressed twice" : "⌘Z, then the toast's Undo"
			let after = await state(workspace)
			#expect(after == before, "\(path) leaves the budget as it was before the approval")
			#expect(after.octoberGroceries == 22_200, "\(path) keeps the change made before the approval")
			#expect(toasts.current == nil, "\(path) retires the toast")
		}
	}

	@Test func anApproveThatOnlyAsksAgainOffersNoToast() async throws {
		try await withAllFeaturesBudget { workspace in
			try #require(await workspace.perform(.setBudget(month: J.october, categoryId: J.groceries, amount: 22_200)))
			try await importSuggestion(workspace, try await proposalText(workspace, expecting: "1.00"))
			let before = await state(workspace)
			let steps = workspace.stepCount
			let toasts = ToastCenter.held()

			await approve(workspace, toasts)

			#expect(workspace.stepCount == steps, "the core asked again and wrote nothing")
			#expect(toasts.current == nil, "no toast whose Undo would take back the October change")
			#expect(await state(workspace) == before)
		}
	}

	@Test func anUndoOfferedAfterAnotherChangeIsNotShown() async throws {
		try await withAllFeaturesBudget { workspace in
			try #require(await workspace.perform(.setBudget(month: J.october, categoryId: J.groceries, amount: 22_200)))
			let decided = workspace.stepCount
			try #require(await workspace.perform(.setBudget(month: J.october, categoryId: J.groceries, amount: 33_300)))
			let toasts = ToastCenter.held()
			toasts.offerUndo("Changed the budgeted amount", icon: .changed, in: workspace, step: decided)
			#expect(toasts.current == nil, "its Undo would take back the later change")
		}
	}

	// MARK: Helpers

	/// What the card's Approve button does, on the card the page shows first.
	private func approve(_ workspace: WorkspaceModel, _ toasts: ToastCenter) async {
		let model = ProposalsModel(workspace: workspace, pasteboard: NoPasteboard())
		await model.load()
		guard let suggestion = model.waiting.first?.suggestions.first else {
			Issue.record("the suggestion has a card")
			return
		}
		await model.approve(suggestion) { toasts.offerUndo(ProposalWords.approved(suggestion.card.op), icon: .approved(suggestion.card.op), in: workspace, step: $0) }
	}

	private struct NoPasteboard: TextPasteboard {
		func copy(_ text: String) {}
		func text() -> String? { nil }
	}

	private func state(_ workspace: WorkspaceModel) async -> Budget {
		let proposals = ProposalsModel(workspace: workspace, pasteboard: NoPasteboard())
		await proposals.load()
		return Budget(
			novemberGroceries: await groceries(workspace, Self.november),
			octoberGroceries: await groceries(workspace, J.october),
			pending: workspace.pendingProposalChanges,
			cardState: (proposals.waiting + proposals.earlier).first?.suggestions.first?.card.state,
			undoName: workspace.overview?.undoName
		)
	}

	private func groceries(_ workspace: WorkspaceModel, _ month: Month) async -> Int64? {
		let screen = BudgetScreenModel(workspace: workspace, month: month)
		await screen.load()
		return (screen.sheet?.groups ?? []).flatMap(\.envelopes).first { $0.id == J.groceries }?.budgeted
	}

	private func importSuggestion(_ workspace: WorkspaceModel, _ text: String) async throws {
		try #require(await workspace.change { try await $0.importProposal(text: text, source: .paste) } != nil)
	}

	/// The reply an AI app sends back for this budget, as RealCoreProposalsTests builds it.
	private func proposalText(_ workspace: WorkspaceModel, expecting budgeted: String? = nil) async throws -> String {
		let formatter = ISO8601DateFormatter()
		formatter.formatOptions = [.withInternetDateTime]
		let asOf = formatter.string(from: Date())
		let export = try #require(try await workspace.quietly { try await $0.aiSnapshot(aiSnapshotDefaults(), today: WorkspaceModel.today(), asOf: asOf) })
		let snapshot = try #require(try JSONSerialization.jsonObject(with: Data(export.json.utf8)) as? [String: Any])
		let budgetId = try #require(snapshot["budgetId"] as? String)
		let expect = budgeted.map { ", \"expect\": { \"budgeted\": \"\($0)\" }" } ?? ""
		return """
		Here is what we suggest.
		```json
		{
		  "format": "veritas.proposal", "version": 1,
		  "basedOn": { "budgetId": "\(budgetId)", "asOf": "\(asOf)" },
		  "title": "Raise groceries",
		  "changes": [
		    { "id": "c1", "op": "budget.set", "month": "2026-11", "category": { "categoryId": "\(J.groceries)", "name": "Groceries" }, "amount": "500.00"\(expect), "reason": "Groceries ran over." }
		  ]
		}
		```
		"""
	}
}
