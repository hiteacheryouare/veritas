import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

final class ProposalFakeSession: BudgetSession, @unchecked Sendable {
	static let proposalId = "p-1"
	static let changeId = "c-1"
	static let slot = "category"

	let canExport = true
	@Guarded var fingerprint = "a"
	@Guarded var movedSinceShown = false
	@Guarded var unresolved: [ProposalUnresolved] = []
	@Guarded var reads: [[ProposalPick]] = []
	@Guarded var approvals: [(picks: [ProposalPick], fingerprint: String, applyAnyway: Bool)] = []

	func overview() async throws -> BudgetOverview {
		BudgetOverview(name: "Household", document: URL(filePath: "/tmp/budget"), readOnly: nil, accountGroups: [])
	}
	func undo() async throws {}
	func redo() async throws {}
	func maintain() async throws {}
	func exportActualZip(to destination: URL) async throws -> [AuditFinding] { [] }
	func observeChanges(_ changed: @escaping @Sendable () -> Void) async throws {}
	func close() async {}

	func card(picks: [ProposalPick]) -> ProposalCard {
		let isPicked = unresolved.isEmpty || picks.contains { $0.changeId == Self.changeId && $0.slot == Self.slot }
		return ProposalCard(
			changeId: Self.changeId, op: "budget.set", reason: "Groceries ran over.", month: nil, state: .pending,
			status: isPicked ? .ready : .needsPick(unresolved: unresolved),
			figures: [], toBudget: [], notes: [], warnings: [], stale: movedSinceShown ? ["Groceries is now 60.00."] : [], large: [],
			approvable: true, rule: nil, ruleMatches: nil, transaction: nil, fingerprint: fingerprint
		)
	}

	func proposals() async throws -> [ProposalSummary] {
		[ProposalSummary(id: Self.proposalId, title: "Cover groceries", source: .otherApp, receivedAt: "2026-12-05T14:02:11Z", asOf: "2026-12-05", total: 1, pending: 1, approved: 0, rejected: 0)]
	}

	func proposal(id: String, today: String, picks: [ProposalPick]) async throws -> ProposalDetail {
		reads.append(picks)
		return ProposalDetail(id: id, title: "Cover groceries", source: .otherApp, receivedAt: "2026-12-05T14:02:11Z", asOf: "2026-12-05", cards: [card(picks: picks)])
	}

	func approveProposalChange(proposalId: String, changeId: String, picks: [ProposalPick], fingerprint: String, applyAnyway: Bool, today: String) async throws -> ProposalApproval {
		approvals.append((picks, fingerprint, applyAnyway))
		if movedSinceShown, !applyAnyway { return .needsConfirmation(card: card(picks: picks)) }
		return .applied(change: Change(entities: [], everything: false))
	}
}

@MainActor
struct ProposalsModelTests {
	let session = ProposalFakeSession()

	func opened() async -> ProposalsModel {
		let workspace = WorkspaceModel(library: SharedBudgetLibrary(session: session), format: MoneyFormat())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		let model = ProposalsModel(workspace: workspace, pasteboard: RecordingPasteboard())
		await model.load()
		return model
	}

	@Test func theSecondClickAnswersTheLinesOnScreenNotOnesThatWereReplaced() async throws {
		session.movedSinceShown = true
		let model = await opened()
		let first = try #require(model.detail?.cards.first)
		#expect(model.approveTitle(first) == "Approve")

		await model.approve(first)
		let shown = try #require(model.detail?.cards.first)
		#expect(shown.stale == ["Groceries is now 60.00."])
		#expect(model.approveTitle(shown) == "Approve Anyway")
		#expect(session.approvals.map(\.applyAnyway) == [false])

		session.fingerprint = "b"
		await model.load()
		let reloaded = try #require(model.detail?.cards.first)
		#expect(reloaded.fingerprint == "b")
		#expect(model.approveTitle(reloaded) == "Approve", "the lines the person confirmed are gone")

		await model.approve(reloaded)
		#expect(session.approvals.map(\.applyAnyway) == [false, false])
		#expect(session.approvals.last?.fingerprint == "b")
		let again = try #require(model.detail?.cards.first)
		#expect(model.approveTitle(again) == "Approve Anyway")

		await model.approve(again)
		#expect(session.approvals.map(\.applyAnyway) == [false, false, true])
	}

	@Test func aReloadOfTheSameCardKeepsTheSecondClick() async throws {
		session.movedSinceShown = true
		let model = await opened()
		await model.approve(try #require(model.detail?.cards.first))
		await model.load()
		let card = try #require(model.detail?.cards.first)
		#expect(model.approveTitle(card) == "Approve Anyway")
	}

	@Test func choosingAnItemForAnUnmatchedNameIsSentWithTheCardAndTheApproval() async throws {
		session.unresolved = [
			ProposalUnresolved(
				slot: ProposalFakeSession.slot, kind: .category, asked: "Food",
				choices: [ProposalChoice(id: "cat-groceries", label: "Food: Groceries"), ProposalChoice(id: "cat-dining", label: "Food: Dining")],
				closest: []
			)
		]
		let model = await opened()
		let card = try #require(model.detail?.cards.first)
		guard case .needsPick(let unresolved) = card.status else {
			Issue.record("the card should ask for a pick")
			return
		}
		#expect(unresolved.first?.asked == "Food")
		#expect(!model.canApprove(card), "nothing can be approved before the pick")
		#expect(model.pickedID(for: ProposalFakeSession.slot, in: card) == nil)

		await model.pick("cat-dining", for: ProposalFakeSession.slot, in: card)
		let pick = ProposalPick(changeId: ProposalFakeSession.changeId, slot: ProposalFakeSession.slot, id: "cat-dining")
		#expect(model.picks == [pick])
		#expect(model.pickedID(for: ProposalFakeSession.slot, in: card) == "cat-dining")
		#expect(session.reads.last == [pick], "the card is computed again with the pick")
		let ready = try #require(model.detail?.cards.first)
		#expect(ready.status == .ready)
		#expect(model.canApprove(ready))

		await model.pick("cat-groceries", for: ProposalFakeSession.slot, in: ready)
		let changed = ProposalPick(changeId: ProposalFakeSession.changeId, slot: ProposalFakeSession.slot, id: "cat-groceries")
		#expect(model.picks == [changed], "a second choice replaces the first")

		await model.approve(try #require(model.detail?.cards.first))
		#expect(session.approvals.last?.picks == [changed])

		await model.pick("", for: ProposalFakeSession.slot, in: try #require(model.detail?.cards.first))
		#expect(model.picks.isEmpty, "going back to Choose… sends no pick")
	}
}
