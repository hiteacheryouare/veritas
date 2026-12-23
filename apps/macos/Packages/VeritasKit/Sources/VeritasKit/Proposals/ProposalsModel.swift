import Foundation
import Observation
import VeritasCore

/// Magic Money's Suggestions: what an AI app suggested, one card per change, and the
/// person's decision on each. The core computes every card; this model only
/// carries the picks and the second click an out-of-date card asks for.
@MainActor
@Observable
public final class ProposalsModel {
	public private(set) var summaries: [ProposalSummary] = []
	public private(set) var selectedID: String?
	public private(set) var detail: ProposalDetail?
	public private(set) var picks: [ProposalPick] = []
	/// Cards whose out-of-date lines were shown: the next Approve applies anyway.
	public private(set) var confirming: Set<String> = []
	/// Why a card was refreshed under the person's finger, by change id.
	public private(set) var changedNotices: [String: String] = [:]
	public private(set) var problem: String?
	public private(set) var names = BudgetNames.empty
	public private(set) var goals: [GoalSummary] = []
	public var removalRequest: ProposalSummary?

	@ObservationIgnored private let workspace: WorkspaceModel
	@ObservationIgnored private let pasteboard: any TextPasteboard

	public init(workspace: WorkspaceModel, pasteboard: any TextPasteboard) {
		self.workspace = workspace
		self.pasteboard = pasteboard
	}

	public var format: MoneyFormat { workspace.format }

	public var selected: ProposalSummary? {
		summaries.first { $0.id == selectedID }
	}

	public func load() async {
		guard let read = await workspace.report({ session in
			let list = try await session.proposals()
			return list
		}) else { return }
		summaries = read
		if !read.contains(where: { $0.id == selectedID }) {
			selectedID = read.first?.id
			picks = []
			confirming = []
			changedNotices = [:]
		}
		await loadDetail()
	}

	public func select(_ id: String?) async {
		guard id != selectedID else { return }
		selectedID = id
		picks = []
		confirming = []
		changedNotices = [:]
		problem = nil
		await loadDetail()
	}

	public func paste() async {
		guard let text = pasteboard.text(), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
			problem = "The clipboard has no text."
			return
		}
		await importText(text, source: .paste)
	}

	public func importFile(_ url: URL) async {
		let text: String
		do {
			text = try String(contentsOf: url, encoding: .utf8)
		} catch {
			problem = "We couldn't read \(url.lastPathComponent) as text."
			return
		}
		await importText(text, source: .file)
	}

	public func copyInstructions() {
		pasteboard.copy(proposalInstructions())
	}

	public func importText(_ text: String, source: ProposalSource) async {
		problem = nil
		guard let imported = await workspace.change(inline: { problem = $0 }, { try await $0.importProposal(text: text, source: source) }) else { return }
		selectedID = imported.proposalId
		picks = []
		confirming = []
		changedNotices = [:]
		await load()
	}

	@discardableResult
	public func approve(_ card: ProposalCard) async -> Bool {
		guard let proposalId = selectedID else { return false }
		problem = nil
		let applyAnyway = confirming.contains(card.changeId)
		let picks = picks
		let today = WorkspaceModel.today()
		let answer = await workspace.change(
			inline: { problem = $0 },
			wrote: { if case .applied = $0 { true } else { false } },
			{
				try await $0.approveProposalChange(
					proposalId: proposalId, changeId: card.changeId, picks: picks, fingerprint: card.fingerprint, applyAnyway: applyAnyway, today: today
				)
			}
		)
		var applied = false
		switch answer {
		case .applied:
			applied = true
			confirming.remove(card.changeId)
			changedNotices[card.changeId] = nil
		case .changed(let fresh, let message):
			confirming.remove(card.changeId)
			changedNotices[card.changeId] = message
			replace(fresh)
		case .needsConfirmation(let fresh):
			replace(fresh)
			confirming.insert(card.changeId)
		case nil:
			break
		}
		await load()
		return applied
	}

	public func reject(_ card: ProposalCard) async {
		guard let proposalId = selectedID else { return }
		problem = nil
		await workspace.change(inline: { problem = $0 }, { try await $0.rejectProposalChange(proposalId: proposalId, changeId: card.changeId) })
		confirming.remove(card.changeId)
		changedNotices[card.changeId] = nil
		await load()
	}

	public func confirmRemoval() async {
		guard let request = removalRequest else { return }
		removalRequest = nil
		problem = nil
		await workspace.change(inline: { problem = $0 }, { try await $0.removeProposal(id: request.id) })
		await load()
	}

	public func pick(_ id: String, for slot: String, in card: ProposalCard) async {
		picks.removeAll { $0.changeId == card.changeId && $0.slot == slot }
		if !id.isEmpty { picks.append(ProposalPick(changeId: card.changeId, slot: slot, id: id)) }
		confirming.remove(card.changeId)
		await loadDetail()
	}

	public func pickedID(for slot: String, in card: ProposalCard) -> String? {
		picks.first { $0.changeId == card.changeId && $0.slot == slot }?.id
	}

	/// Every item of a kind, for a reference the AI named that matched nothing.
	public func allChoices(of kind: ProposalRefKind) -> [ProposalChoice] {
		switch kind {
		case .category:
			names.categoryGroups.flatMap(\.envelopes).map { ProposalChoice(id: $0.id, label: $0.name) }
		case .goal:
			goals.filter { $0.state != .closed }.map { ProposalChoice(id: $0.id, label: $0.name) }
		case .account:
			names.openAccounts.map { ProposalChoice(id: $0.id, label: $0.name) }
		case .payee:
			names.payees.filter { $0.transferAccountId == nil }.map { ProposalChoice(id: $0.id, label: $0.name) }
		}
	}

	public func isDecided(_ card: ProposalCard) -> Bool {
		card.state != .pending
	}

	public func canApprove(_ card: ProposalCard) -> Bool {
		guard card.state == .pending, card.approvable else { return false }
		if case .ready = card.status { return true }
		return false
	}

	public func approveTitle(_ card: ProposalCard) -> String {
		confirming.contains(card.changeId) ? "Approve Anyway" : "Approve"
	}

	public func ruleLines(_ draft: RuleDraft) -> (when: [String], then: [String]) {
		(
			draft.conditions.map { RuleWords.condition($0, names: names, format: format) },
			draft.actions.map { RuleWords.action($0, names: names, format: format) }
		)
	}

	private func replace(_ card: ProposalCard) {
		guard var detail, let index = detail.cards.firstIndex(where: { $0.changeId == card.changeId }) else { return }
		if detail.cards[index].fingerprint != card.fingerprint { confirming.remove(card.changeId) }
		detail.cards[index] = card
		self.detail = detail
	}

	private func loadDetail() async {
		guard let id = selectedID else {
			detail = nil
			return
		}
		let picks = picks
		let today = WorkspaceModel.today()
		guard let read = await workspace.report({ try await $0.proposal(id: id, today: today, picks: picks) }) else { return }
		guard id == selectedID else { return }
		let fingerprints = Dictionary(detail?.cards.map { ($0.changeId, $0.fingerprint) } ?? [], uniquingKeysWith: { $1 })
		for card in read.cards where fingerprints[card.changeId] != card.fingerprint {
			confirming.remove(card.changeId)
		}
		detail = read
		if read.cards.contains(where: { card in
			if case .needsPick = card.status { true } else { false }
		}) || read.cards.contains(where: { $0.rule != nil }) {
			await loadNames()
		}
	}

	private func loadNames() async {
		guard names == .empty else { return }
		names = await workspace.budgetNames()
		goals = await workspace.goals()
	}
}
