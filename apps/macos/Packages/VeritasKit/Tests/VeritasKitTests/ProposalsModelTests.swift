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
	@Guarded var groups: [EnvelopeGroup] = []
	@Guarded var reads: [[ProposalPick]] = []
	@Guarded var heldPicks: [ProposalPick]?
	@Guarded var dismissedAll = 0
	@Guarded var approvalFailure: FfiError?
	@Guarded var approvals: [(picks: [ProposalPick], fingerprint: String, applyAnyway: Bool)] = []

	func overview() async throws -> BudgetOverview {
		BudgetOverview(name: "Household", document: URL(filePath: "/tmp/budget"), readOnly: nil, accountGroups: [])
	}
	func undo() async throws {}
	func redo() async throws {}
	func maintain() async throws {}
	func exportActualZip(to destination: URL, options: ActualExportOptions) async throws -> [AuditFinding] { [] }
	func observeChanges(_ changed: @escaping @Sendable () -> Void) async throws {}
	func close() async {}

	func card(picks: [ProposalPick]) -> ProposalCard {
		let isPicked = unresolved.isEmpty || picks.contains { $0.changeId == Self.changeId && $0.slot == Self.slot }
		return ProposalCard(
			changeId: Self.changeId, op: "budget.set", summary: "Set the December budget for Groceries to $60.00.", reason: "Groceries ran over.", month: nil, state: .pending,
			status: isPicked ? .ready : .needsPick(unresolved: unresolved),
			figures: [], toBudget: [], notes: [], warnings: [], stale: movedSinceShown ? ["Groceries is now 60.00."] : [], large: [],
			approvable: true, rule: nil, ruleMatches: nil, transaction: nil, countedBefore: nil, fingerprint: fingerprint
		)
	}

	func proposals() async throws -> [ProposalSummary] {
		[ProposalSummary(id: Self.proposalId, title: "Cover groceries", source: .otherApp, receivedAt: "2026-12-05T14:02:11Z", asOf: "2026-12-05", total: 1, pending: 1, approved: 0, rejected: 0)]
	}

	func proposal(id: String, today: String, picks: [ProposalPick]) async throws -> ProposalDetail {
		reads.append(picks)
		while heldPicks == picks { try await Task.sleep(for: .milliseconds(5)) }
		return ProposalDetail(id: id, title: "Cover groceries", source: .otherApp, receivedAt: "2026-12-05T14:02:11Z", asOf: "2026-12-05", cards: [card(picks: picks)], groups: [])
	}

	func budgetMonth(_ month: Month, today: String) async throws -> BudgetMonth {
		BudgetMonth(
			month: month, firstMonth: month, lastMonth: month, toBudget: 0, toBudgetTone: .neutral, income: 0, fromLastMonth: 0, overspentLastMonth: 0,
			budgeted: 0, forNextMonth: 0, spent: 0, available: 0, groups: groups, oldScaleNotice: nil, availableFunds: 0, budgetedTotal: 0, allocation: []
		)
	}

	func rejectWaitingChanges(proposalId: String) async throws { dismissedAll += 1 }

	func approveProposalChange(proposalId: String, changeId: String, picks: [ProposalPick], fingerprint: String, applyAnyway: Bool, today: String) async throws -> ProposalApproval {
		approvals.append((picks, fingerprint, applyAnyway))
		if let approvalFailure { throw approvalFailure }
		if movedSinceShown, !applyAnyway { return .needsConfirmation(card: card(picks: picks)) }
		return .applied(change: Change(entities: [], everything: false))
	}
}

@MainActor
struct ProposalsModelTests {
	let session = ProposalFakeSession()

	func opened(approvePause: Duration = .zero) async -> ProposalsModel {
		let workspace = WorkspaceModel(library: SharedBudgetLibrary(session: session), format: MoneyFormat())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		let model = ProposalsModel(workspace: workspace, pasteboard: RecordingPasteboard(), approvePause: approvePause)
		await model.load()
		return model
	}

	@Test func theSecondClickAnswersTheLinesOnScreenNotOnesThatWereReplaced() async throws {
		session.movedSinceShown = true
		let model = await opened()
		let first = try #require(model.waiting.first?.suggestions.first)
		#expect(model.approveTitle(first) == "Approve")

		await model.approve(first)
		let shown = try #require(model.waiting.first?.suggestions.first)
		#expect(shown.card.stale == ["Groceries is now 60.00."])
		#expect(model.approveTitle(shown) == "Approve Anyway")
		#expect(model.canApprove(shown) && !model.canApproveWithKeyboard(shown), "PROP-4.3: a held or repeated ⌘Return never gives the second answer")
		#expect(session.approvals.map(\.applyAnyway) == [false])

		await model.approve(shown, having: LinesToRead())
		#expect(session.approvals.map(\.applyAnyway) == [false], "what it asks isn't on screen yet")

		session.fingerprint = "b"
		await model.load()
		let reloaded = try #require(model.waiting.first?.suggestions.first)
		#expect(reloaded.card.fingerprint == "b")
		#expect(model.approveTitle(reloaded) == "Approve", "the lines the person confirmed are gone")

		await model.approve(reloaded)
		#expect(session.approvals.map(\.applyAnyway) == [false, false])
		#expect(session.approvals.last?.fingerprint == "b")
		let again = try #require(model.waiting.first?.suggestions.first)
		#expect(model.approveTitle(again) == "Approve Anyway")

		await model.approve(again)
		#expect(session.approvals.map(\.applyAnyway) == [false, false, true])
	}

	@Test func theSecondClickOfADoubleClickNeverApprovesAnyway() async throws {
		session.movedSinceShown = true
		let model = await opened(approvePause: .milliseconds(200))
		await model.approve(try #require(model.waiting.first?.suggestions.first))
		let shown = try #require(model.waiting.first?.suggestions.first)
		#expect(model.approveTitle(shown) == "Approve Anyway" && model.canApprove(shown))
		await model.approve(shown)
		#expect(session.approvals.map(\.applyAnyway) == [false], "the button only just changed under the pointer")
		try await Task.sleep(for: .milliseconds(250))
		await model.approve(shown)
		#expect(session.approvals.map(\.applyAnyway) == [false, true])
	}

	@Test func aReloadOfTheSameCardKeepsTheSecondClick() async throws {
		session.movedSinceShown = true
		let model = await opened()
		await model.approve(try #require(model.waiting.first?.suggestions.first))
		await model.load()
		let card = try #require(model.waiting.first?.suggestions.first)
		#expect(model.approveTitle(card) == "Approve Anyway")
	}

	@Test func theStepToUndoIsTheDecisionsOwnAndComesBeforeTheCardsAreReadAgain() async throws {
		let model = await opened()
		let card = try #require(model.waiting.first?.suggestions.first)
		let reads = session.reads.count
		var step: Int?
		let isApplied = await model.approve(card) {
			step = $0
			#expect(session.reads.count == reads)
			#expect(model.waiting.isEmpty)
		}
		#expect(isApplied)
		#expect(step == 1)
		#expect(session.reads.count == reads + 1)
	}

	@Test func anEmptyPastesMessageGoesOnceSomethingIsDecided() async throws {
		let model = await opened()
		await model.paste()
		#expect(model.problem != nil)
		#expect(await model.approve(try #require(model.waiting.first?.suggestions.first)))
		#expect(model.problem == nil)
	}

	@Test func theFirstPickKeepsTwoOpenNamesInTheirOrder() async throws {
		func open(_ slot: String) -> ProposalUnresolved { ProposalUnresolved(slot: slot, kind: .category, asked: slot, choices: [ProposalChoice(id: "a", label: "A")], closest: []) }
		session.unresolved = [open("from"), open("to")]
		let model = await opened()
		await model.pick("a", for: "to", in: try #require(model.waiting.first?.suggestions.first))
		session.unresolved = [open("from")]
		await model.load()
		let card = try #require(model.waiting.first?.suggestions.first)
		#expect(model.namesToChoose(on: card).map(\.slot) == ["from", "to"])
	}

	@Test func aDecisionThatFailsSaysWhyOnItsOwnCardUntilTheNextTry() async throws {
		let model = await opened()
		let card = try #require(model.waiting.first?.suggestions.first)
		session.approvalFailure = .Invalid(message: "That envelope no longer exists.")
		#expect(await model.approve(card) == false)
		#expect(model.cardProblems[card.id] == "That envelope no longer exists.")
		#expect(model.problem == nil, "the page's own line is for replies")
		#expect(model.waiting.first?.suggestions.first?.id == card.id)

		session.approvalFailure = nil
		#expect(await model.approve(card))
		#expect(model.cardProblems.isEmpty)
	}

	@Test func anOlderReadThatFinishesLastDoesNotReplaceANewerOne() async throws {
		session.unresolved = [ProposalUnresolved(slot: ProposalFakeSession.slot, kind: .category, asked: "Food", choices: [ProposalChoice(id: "cat-dining", label: "Food: Dining")], closest: [])]
		let model = await opened()
		let card = try #require(model.waiting.first?.suggestions.first)

		session.heldPicks = []
		let older = Task { await model.load() }
		while session.reads.count < 2 { await Task.yield() }
		await model.pick("cat-dining", for: ProposalFakeSession.slot, in: card)
		session.heldPicks = nil
		await older.value
		#expect(model.waiting.first?.suggestions.first?.card.status == .ready)
	}

	@Test func theSameStateIsReadOnceUntilSomethingChanges() async {
		let model = await opened()
		await model.loadIfChanged()
		#expect(session.reads.count == 1)
	}

	@Test func dismissingAllCountsWhatWaitsAndIsHeldWhileOneIsBeingDecided() async throws {
		let model = await opened()
		let batch = try #require(model.waiting.first)
		#expect(model.canDismissAll(batch))
		model.dismissalRequest = batch
		model.dismissalRequest = nil
		#expect(await model.confirmDismissal(of: batch) == 1, "the confirm closes before its action's task runs")
		#expect(session.dismissedAll == 1)
	}

	@Test func anUnmatchedNameIsOfferedOnlyEnvelopesTheChangeCanUseAndSaysWhichGroupASharedNameIsIn() async throws {
		session.groups = [
			group("Everyday", isIncome: false, ["Groceries", "Travel"]),
			group("Work", isIncome: false, ["Travel"]),
			group("Income", isIncome: true, ["Salary"])
		]
		session.unresolved = [ProposalUnresolved(slot: ProposalFakeSession.slot, kind: .category, asked: "Trips", choices: [], closest: [])]
		let model = await opened()
		let spending = ["Groceries", "Travel in Everyday", "Travel in Work"]
		#expect(model.allChoices(of: .category, for: "budget.set").map(\.label) == spending)
		#expect(model.allChoices(of: .category, for: "budget.move").map(\.label) == spending)
		#expect(model.allChoices(of: .category, for: "transaction.categorize").map(\.label) == spending + ["Salary"])

		session.groups.append(group("Later", isIncome: false, ["Trips"]))
		await model.load()
		#expect(model.allChoices(of: .category, for: "budget.set").map(\.label) == spending + ["Trips"], "an envelope added since is offered too")
	}

	private func group(_ name: String, isIncome: Bool, _ envelopes: [String]) -> EnvelopeGroup {
		EnvelopeGroup(
			id: name, name: name, isIncome: isIncome, hidden: false, budgeted: 0, spent: 0, available: 0,
			envelopes: envelopes.map {
				EnvelopeRow(id: "\(name)-\($0)", name: $0, hidden: false, budgeted: 0, spent: 0, available: 0, carryover: false, tone: .neutral, fill: 0, note: nil)
			}
		)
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
		let card = try #require(model.waiting.first?.suggestions.first)
		guard case .needsPick(let unresolved) = card.card.status else {
			Issue.record("the card should ask for a pick")
			return
		}
		#expect(unresolved.first?.asked == "Food")
		#expect(!model.canApprove(card), "nothing can be approved before the pick")
		#expect(model.pickedID(for: ProposalFakeSession.slot, in: card) == nil)

		await model.pick("cat-dining", for: ProposalFakeSession.slot, in: card)
		let pick = ProposalPick(changeId: ProposalFakeSession.changeId, slot: ProposalFakeSession.slot, id: "cat-dining")
		#expect(model.picks == [ProposalFakeSession.proposalId: [pick]])
		#expect(model.pickedID(for: ProposalFakeSession.slot, in: card) == "cat-dining")
		#expect(session.reads.last == [pick], "the card is computed again with the pick")
		let ready = try #require(model.waiting.first?.suggestions.first)
		#expect(ready.card.status == .ready)
		#expect(model.canApprove(ready))
		#expect(model.namesToChoose(on: ready).map(\.slot) == [ProposalFakeSession.slot], "the picker stays, so a wrong pick can be changed")

		await model.pick("cat-groceries", for: ProposalFakeSession.slot, in: ready)
		let changed = ProposalPick(changeId: ProposalFakeSession.changeId, slot: ProposalFakeSession.slot, id: "cat-groceries")
		#expect(model.picks == [ProposalFakeSession.proposalId: [changed]], "a second choice replaces the first")

		await model.approve(try #require(model.waiting.first?.suggestions.first))
		#expect(session.approvals.last?.picks == [changed])

		await model.pick("", for: ProposalFakeSession.slot, in: try #require(model.waiting.first?.suggestions.first))
		#expect(model.picks.isEmpty, "going back to Choose… sends no pick")
	}
}
