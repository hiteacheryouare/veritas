import Foundation
import Observation
import VeritasCore

/// One change an AI app suggested, and the reply it came in.
public struct Suggestion: Identifiable, Equatable, Sendable {
	public struct ID: Hashable, Sendable {
		public let proposalId: String
		public let changeId: String
	}

	public let proposalId: String
	public var card: ProposalCard

	public var id: ID { ID(proposalId: proposalId, changeId: card.changeId) }
}

/// The suggestions of one reply, either the ones waiting or the ones decided.
public struct SuggestionBatch: Identifiable, Equatable, Sendable {
	public let summary: ProposalSummary
	public let suggestions: [Suggestion]

	public var id: String { summary.id }
}

/// Magic Money's Suggestions: what an AI app suggested, one card per change, and the
/// person's decision on each. The core computes every card; this model only
/// carries the picks and the second click an out-of-date card asks for.
@MainActor
@Observable
public final class ProposalsModel {
	public private(set) var hasLoaded = false
	/// The last read failed, so an empty list here doesn't mean nothing is waiting.
	public private(set) var didFailToLoad = false
	public private(set) var summaries: [ProposalSummary] = []
	public private(set) var details: [String: ProposalDetail] = [:]
	public private(set) var picks: [String: [ProposalPick]] = [:]
	private var asked: [Suggestion.ID: [ProposalUnresolved]] = [:]
	/// Cards whose out-of-date lines were shown: the next Approve applies anyway.
	public internal(set) var confirming: Set<Suggestion.ID> = []
	/// Why a card was refreshed under the person's finger.
	public private(set) var changedNotices: [Suggestion.ID: String] = [:]
	public private(set) var working: Set<Suggestion.ID> = []
	public private(set) var problem: String?
	/// Why the last decision on a card wasn't made.
	public private(set) var cardProblems: [Suggestion.ID: String] = [:]
	public private(set) var names = BudgetNames.empty
	public private(set) var goals: [GoalSummary] = []
	public var dismissalRequest: SuggestionBatch?
	public var removalRequest: ProposalSummary?

	@ObservationIgnored private let workspace: WorkspaceModel
	@ObservationIgnored private let pasteboard: any TextPasteboard
	@ObservationIgnored private let approvePause: Duration
	/// When Approve on a card that changed under the pointer takes a click again.
	@ObservationIgnored private var heldUntil: [Suggestion.ID: ContinuousClock.Instant] = [:]
	@ObservationIgnored private var loading: (key: LoadKey, task: Task<Void, Never>)?
	@ObservationIgnored private var loaded: LoadKey?

	private struct LoadKey: Equatable {
		let changeCount: Int
		let today: String
		let picks: [String: [ProposalPick]]
	}

	private var key: LoadKey { LoadKey(changeCount: workspace.changeCount, today: WorkspaceModel.today(), picks: picks) }

	/// `approvePause` keeps the second click of a slow double-click from approving what the first one turned up.
	public init(workspace: WorkspaceModel, pasteboard: any TextPasteboard, approvePause: Duration = .milliseconds(500)) {
		self.workspace = workspace
		self.approvePause = approvePause
		self.pasteboard = pasteboard
	}

	public var format: MoneyFormat { workspace.format }
	public var isReadOnly: Bool { workspace.readOnly != nil }

	/// Replies with something left to decide, newest first.
	public var waiting: [SuggestionBatch] { batches { $0.state == .pending } }
	/// What the person approved or dismissed, newest reply first.
	public var earlier: [SuggestionBatch] { batches { $0.state != .pending } }

	private func batches(_ isIncluded: (ProposalCard) -> Bool) -> [SuggestionBatch] {
		summaries.compactMap { summary in
			let cards = (details[summary.id]?.cards ?? []).filter(isIncluded)
			guard !cards.isEmpty else { return nil }
			return SuggestionBatch(summary: summary, suggestions: cards.map { Suggestion(proposalId: summary.id, card: $0) })
		}
	}

	/// Every card again. The newest call wins, and calls for the same state share one read.
	public func load() async {
		let key = key
		if let loading, loading.key == key { return await loading.task.value }
		let task = Task { await read(key) }
		loading = (key, task)
		await task.value
	}

	public func loadIfChanged() async {
		if loaded != key { await load() }
	}

	private func read(_ key: LoadKey) async {
		let read = await workspace.report { session in
			var details: [String: ProposalDetail] = [:]
			let summaries = try await session.proposals()
			for summary in summaries {
				details[summary.id] = try await session.proposal(id: summary.id, today: key.today, picks: key.picks[summary.id] ?? [])
			}
			return (summaries: summaries, details: details)
		}
		guard loading?.key == key else { return }
		loading = nil
		hasLoaded = true
		didFailToLoad = read == nil
		guard let read else { return }
		loaded = key
		for summary in read.summaries { settle(details[summary.id], read.details[summary.id]) }
		summaries = read.summaries
		details = read.details
		await refreshNamesIfNeeded()
	}

	public func paste() async {
		guard let text = pasteboard.text(), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
			problem = "There's no text on the clipboard. Copy the AI app's whole reply, then paste it here."
			return
		}
		await importText(text, source: .paste)
	}

	public func importFile(_ url: URL) async {
		let text: String
		do {
			text = try String(contentsOf: url, encoding: .utf8)
		} catch {
			problem = "We couldn't read \(url.lastPathComponent) as text. Save the reply as a plain text file, and open that instead."
			return
		}
		await importText(text, source: .file)
	}

	public func copyInstructions() {
		pasteboard.copy(proposalInstructions())
	}

	public func importText(_ text: String, source: ProposalSource) async {
		problem = nil
		guard await workspace.change(inline: { problem = $0 }, { try await $0.importProposal(text: text, source: source) }) != nil else { return }
		await load()
	}

	/// `decided` gets the step to undo as soon as the change is saved, before every card is read again.
	@discardableResult
	public func approve(_ suggestion: Suggestion, having read: LinesToRead, decided: (_ step: Int) -> Void = { _ in }) async -> Bool {
		let id = suggestion.id
		if let held = heldUntil[id], .now < held { return false }
		guard !linesToRead(on: [suggestion.id]).hasNew(since: read) else { return false }
		guard working.insert(id).inserted else { return false }
		defer { working.remove(id) }
		cardProblems[id] = nil
		let applyAnyway = confirming.contains(id)
		let picks = picks[id.proposalId] ?? []
		let today = WorkspaceModel.today()
		var step: Int?
		let answer = await workspace.change(
			inline: { cardProblems[id] = $0 },
			wrote: { if case .applied = $0 { true } else { false } },
			recorded: { step = $0 },
			{
				try await $0.approveProposalChange(
					proposalId: id.proposalId, changeId: id.changeId, picks: picks, fingerprint: suggestion.card.fingerprint, applyAnyway: applyAnyway, today: today
				)
			}
		)
		var applied = false
		switch answer {
		case .applied:
			applied = true
			problem = nil
			settle([id], as: .approved)
			confirming.remove(id)
			changedNotices[id] = nil
			if let step { decided(step) }
		case .changed(let fresh, let message):
			confirming.remove(id)
			changedNotices[id] = message
			replace(fresh, in: id.proposalId)
		case .needsConfirmation(let fresh):
			replace(fresh, in: id.proposalId)
			confirming.insert(id)
		case nil:
			break
		}
		await load()
		switch answer {
		case .changed, .needsConfirmation: heldUntil[id] = .now + approvePause
		case .applied, nil: heldUntil[id] = nil
		}
		return applied
	}

	@discardableResult
	public func dismiss(_ suggestion: Suggestion, decided: (_ step: Int) -> Void = { _ in }) async -> Bool {
		let id = suggestion.id
		guard working.insert(id).inserted else { return false }
		defer { working.remove(id) }
		cardProblems[id] = nil
		var step: Int?
		let done: Void? = await workspace.change(
			inline: { cardProblems[id] = $0 },
			recorded: { step = $0 },
			{ try await $0.rejectProposalChange(proposalId: id.proposalId, changeId: id.changeId) }
		)
		confirming.remove(id)
		changedNotices[id] = nil
		if done != nil {
			problem = nil
			settle([id], as: .rejected)
			if let step { decided(step) }
		}
		await load()
		return done != nil
	}

	/// Everything still waiting in `request`, the reply the person was asked about, as one step.
	/// Returns how many were dismissed.
	@discardableResult
	public func confirmDismissal(of request: SuggestionBatch, decided: (_ count: Int, _ step: Int) -> Void = { _, _ in }) async -> Int {
		dismissalRequest = nil
		guard let batch = waiting.first(where: { $0.id == request.id }), canDismissAll(batch) else { return 0 }
		let ids = batch.suggestions.map(\.id)
		working.formUnion(ids)
		defer { working.subtract(ids) }
		problem = nil
		var step: Int?
		let done: Void? = await workspace.change(inline: { problem = $0 }, recorded: { step = $0 }, { try await $0.rejectWaitingChanges(proposalId: batch.id) })
		for id in ids {
			confirming.remove(id)
			changedNotices[id] = nil
		}
		if done != nil {
			settle(ids, as: .rejected)
			if let step { decided(ids.count, step) }
		}
		await load()
		return done == nil ? 0 : ids.count
	}

	public func confirmRemoval(of request: ProposalSummary) async {
		removalRequest = nil
		problem = nil
		await workspace.change(inline: { problem = $0 }, { try await $0.removeProposal(id: request.id) })
		await load()
	}

	public func pick(_ choice: String, for slot: String, in suggestion: Suggestion) async {
		let id = suggestion.id
		asked[id] = namesToChoose(on: suggestion)
		var chosen = picks[id.proposalId] ?? []
		chosen.removeAll { $0.changeId == id.changeId && $0.slot == slot }
		if !choice.isEmpty { chosen.append(ProposalPick(changeId: id.changeId, slot: slot, id: choice)) }
		picks[id.proposalId] = chosen.isEmpty ? nil : chosen
		confirming.remove(id)
		await load()
	}

	/// The names on a card the person picks an item for. One they already picked for stays, so it can be changed.
	public func namesToChoose(on suggestion: Suggestion) -> [ProposalUnresolved] {
		var open: [ProposalUnresolved] = []
		if case .needsPick(let unresolved) = suggestion.card.status { open = unresolved }
		let known = asked[suggestion.id] ?? []
		let kept = known.compactMap { item in
			open.first { $0.slot == item.slot } ?? (pickedID(for: item.slot, in: suggestion) == nil ? nil : item)
		}
		return kept + open.filter { item in !known.contains { $0.slot == item.slot } }
	}

	/// What the picker for a name offers: what the core matched, or every item of its kind.
	public func choices(for item: ProposalUnresolved, on suggestion: Suggestion) -> [ProposalChoice] {
		item.choices.isEmpty ? allChoices(of: item.kind, for: suggestion.card.op) : item.choices
	}

	public func pickedID(for slot: String, in suggestion: Suggestion) -> String? {
		picks[suggestion.proposalId]?.first { $0.changeId == suggestion.card.changeId && $0.slot == slot }?.id
	}

	/// Every item of a kind, for a reference the AI named that matched nothing. A budget change
	/// can't be made to an income envelope (PROP-3.7, 3.8), so it isn't offered one.
	func allChoices(of kind: ProposalRefKind, for op: String) -> [ProposalChoice] {
		switch kind {
		case .category:
			envelopeChoices(in: op.hasPrefix("budget.") ? names.categoryGroups.filter { !$0.isIncome } : names.categoryGroups)
		case .goal:
			goals.filter { $0.state != .closed }.map { ProposalChoice(id: $0.id, label: $0.name) }
		case .account:
			names.openAccounts.map { ProposalChoice(id: $0.id, label: $0.name) }
		case .payee:
			names.payees.filter { $0.transferAccountId == nil }.map { ProposalChoice(id: $0.id, label: $0.name) }
		}
	}

	/// A name two groups share says which group it is in, as the core's own choices do.
	private func envelopeChoices(in groups: [EnvelopeGroup]) -> [ProposalChoice] {
		let counts = Dictionary(groups.flatMap(\.envelopes).map { ($0.name, 1) }, uniquingKeysWith: +)
		return groups.flatMap { group in
			group.envelopes.map { ProposalChoice(id: $0.id, label: counts[$0.name] == 1 ? $0.name : "\($0.name) in \(group.name)") }
		}
	}

	public func canApprove(_ suggestion: Suggestion) -> Bool {
		let card = suggestion.card
		guard !isReadOnly, card.state == .pending, card.approvable, !working.contains(suggestion.id) else { return false }
		if case .ready = card.status { return true }
		return false
	}

	/// Approve Anyway takes a click: ⌘Return never answers it (docs/finance/proposals.md PROP-4.3).
	public func canApproveWithKeyboard(_ suggestion: Suggestion) -> Bool {
		canApprove(suggestion) && !confirming.contains(suggestion.id)
	}

	public func canDismissAll(_ batch: SuggestionBatch) -> Bool {
		!isReadOnly && working.isDisjoint(with: batch.suggestions.map(\.id))
	}

	public func canDismiss(_ suggestion: Suggestion) -> Bool {
		!isReadOnly && suggestion.card.state == .pending && !working.contains(suggestion.id)
	}

	/// Everything the cards say about approving them.
	public var linesToRead: LinesToRead { linesToRead(on: waiting.flatMap(\.suggestions).map(\.id)) }

	public func linesToRead(on ids: [Suggestion.ID]) -> LinesToRead {
		let cards = waiting.flatMap(\.suggestions).filter { ids.contains($0.id) }
		return LinesToRead(notes: Dictionary(uniqueKeysWithValues: cards.map { ("\($0.id.proposalId).\($0.id.changeId)", note(on: $0)) }))
	}

	private func note(on suggestion: Suggestion) -> LinesToRead.Note {
		let (card, notice) = (suggestion.card, changedNotices[suggestion.id])
		let anyway = confirming.contains(suggestion.id) ? [approveTitle(suggestion)] : []
		return LinesToRead.Note(
			[card.fingerprint, approveTitle(suggestion), notice ?? ""], says: ([notice ?? card.summary] + card.stale + card.warnings + anyway).joined(separator: " ")
		)
	}

	public func approveTitle(_ suggestion: Suggestion) -> String {
		confirming.contains(suggestion.id) ? MagicMoneyWords.approveAnyway : MagicMoneyWords.approve
	}

	public func ruleLines(_ draft: RuleDraft) -> (when: [String], then: [String]) {
		(
			draft.conditions.map { RuleWords.condition($0, names: names, format: format) },
			draft.actions.map { RuleWords.action($0, names: names, format: format) }
		)
	}

	private func replace(_ card: ProposalCard, in proposalId: String) {
		guard var detail = details[proposalId], let index = detail.cards.firstIndex(where: { $0.changeId == card.changeId }) else { return }
		if detail.cards[index].fingerprint != card.fingerprint {
			confirming.remove(Suggestion(proposalId: proposalId, card: card).id)
		}
		detail.cards[index] = card
		details[proposalId] = detail
	}

	/// The core's answer shows at once; reading every other card again can take seconds in a large budget.
	private func settle(_ ids: [Suggestion.ID], as state: ProposalChangeState) {
		for id in ids {
			guard let index = details[id.proposalId]?.cards.firstIndex(where: { $0.changeId == id.changeId }) else { continue }
			details[id.proposalId]?.cards[index].state = state
		}
	}

	/// A card whose figures moved asks for its second click again.
	private func settle(_ old: ProposalDetail?, _ new: ProposalDetail?) {
		guard let new else { return }
		let fingerprints = Dictionary(old?.cards.map { ($0.changeId, $0.fingerprint) } ?? [], uniquingKeysWith: { $1 })
		for card in new.cards where fingerprints[card.changeId] != card.fingerprint {
			confirming.remove(Suggestion.ID(proposalId: new.id, changeId: card.changeId))
		}
	}

	private func refreshNamesIfNeeded() async {
		let needsNames = details.values.lazy.flatMap(\.cards).contains { card in
			if case .needsPick = card.status { true } else { card.rule != nil }
		}
		guard needsNames else { return }
		names = await workspace.budgetNames()
		goals = await workspace.goals()
	}
}
