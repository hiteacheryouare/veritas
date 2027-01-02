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
	/// Changes in a group that Approve and Dismiss leave waiting.
	private(set) var unchecked: Set<Suggestion.ID> = []
	/// The core's answer for each group that isn't all checked.
	private(set) var partial: [SuggestionGroup.ID: CheckedRead] = [:]
	public private(set) var groupNotices: [SuggestionGroup.ID: String] = [:]
	public private(set) var groupProblems: [SuggestionGroup.ID: String] = [:]
	public private(set) var names = BudgetNames.empty
	public private(set) var goals: [GoalSummary] = []

	@ObservationIgnored private var removing: Set<String> = []
	@ObservationIgnored private let workspace: WorkspaceModel
	@ObservationIgnored private let pasteboard: any TextPasteboard
	@ObservationIgnored private let approvePause: Duration
	/// When Approve on a card that changed under the pointer takes a click again.
	@ObservationIgnored private var heldUntil: [Suggestion.ID: ContinuousClock.Instant] = [:]
	@ObservationIgnored private var groupHeldUntil: [SuggestionGroup.ID: ContinuousClock.Instant] = [:]
	@ObservationIgnored private var loading: (key: LoadKey, task: Task<Void, Never>)?
	@ObservationIgnored private var loaded: LoadKey?

	struct CheckedRead {
		let checked: [Suggestion.ID]
		/// What the whole group said at the time, which every figure in it is part of.
		let all: String
		let group: ProposalGroup

		func isFor(_ checked: [Suggestion.ID], of all: ProposalGroup) -> Bool { self.checked == checked && self.all == all.fingerprint }
	}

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
	public private(set) var isImporting = false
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
		let unchecked = unchecked
		let read = await workspace.report { session in
			var details: [String: ProposalDetail] = [:]
			var partial: [SuggestionGroup.ID: CheckedRead] = [:]
			let summaries = try await session.proposals()
			for summary in summaries {
				let picks = key.picks[summary.id] ?? []
				let detail = try await session.proposal(id: summary.id, today: key.today, picks: picks)
				details[summary.id] = detail
				for all in detail.groups {
					let checked = all.changeIds.map { Suggestion.ID(proposalId: summary.id, changeId: $0) }.filter { !unchecked.contains($0) }
					guard checked.count != all.changeIds.count, let group = try await session.proposalGroup(
						proposalId: summary.id, month: all.month, checked: checked.map(\.changeId), picks: picks, today: key.today
					) else { continue }
					partial[SuggestionGroup.ID(proposalId: summary.id, month: all.month)] = CheckedRead(checked: checked, all: all.fingerprint, group: group)
				}
			}
			return (summaries: summaries, details: details, partial: partial)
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
		partial = read.partial
		for case .group(let group) in items where !group.isCurrent { await readChecked(group.id) }
		await refreshNamesIfNeeded()
	}

	public func setChecked(_ isChecked: Bool, _ suggestion: Suggestion, in id: SuggestionGroup.ID) async {
		guard let group = group(id), canCheck(group), group.isChecked(suggestion) != isChecked else { return }
		if isChecked { unchecked.remove(suggestion.id) } else { unchecked.insert(suggestion.id) }
		await readChecked(id)
	}

	private func readChecked(_ id: SuggestionGroup.ID) async {
		guard let group = group(id), !group.isCurrent, let all = wholeGroup(id) else { return }
		let picks = picks[id.proposalId] ?? [], today = WorkspaceModel.today()
		let read = await workspace.report {
			try await $0.proposalGroup(proposalId: id.proposalId, month: id.month, checked: group.checked.map(\.changeId), picks: picks, today: today)
		}
		guard let read, self.group(id)?.checked == group.checked, wholeGroup(id)?.fingerprint == all.fingerprint else { return }
		guard let read else { return await load() }
		partial[id] = CheckedRead(checked: group.checked, all: all.fingerprint, group: read)
	}

	private func wholeGroup(_ id: SuggestionGroup.ID) -> ProposalGroup? {
		details[id.proposalId]?.groups.first { $0.month == id.month }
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
		isImporting = true
		defer { isImporting = false }
		guard await workspace.change(inline: { problem = $0 }, { try await $0.importProposal(text: text, source: source) }) != nil else { return }
		await load()
	}

	/// `decided` gets the step to undo as soon as the change is saved, before every card is read again.
	@discardableResult
	public func approve(_ suggestion: Suggestion, having read: LinesToRead, decided: (_ step: Int) -> Void = { _ in }) async -> Bool {
		let id = suggestion.id
		if let held = heldUntil[id], .now < held { return false }
		guard !linesToRead(on: [suggestion.id]).stops(read) else { return false }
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

	/// The checked changes, all or none, as one step.
	@discardableResult
	public func approve(_ id: SuggestionGroup.ID, having read: LinesToRead, decided: (_ count: Int, _ step: Int) -> Void = { _, _ in }) async -> Bool {
		if let held = groupHeldUntil[id], .now < held { return false }
		guard let group = group(id), canApprove(group), !linesToRead(on: group).stops(read) else { return false }
		let ids = group.suggestions.map(\.id)
		working.formUnion(ids)
		defer { working.subtract(ids) }
		(groupProblems[id], groupNotices[id], groupHeldUntil[id]) = (nil, nil, nil)
		let picks = picks[id.proposalId] ?? [], today = WorkspaceModel.today()
		var step: Int?
		let answer = await workspace.change(
			inline: { groupProblems[id] = $0 },
			wrote: { if case .applied = $0 { true } else { false } },
			recorded: { step = $0 },
			{
				try await $0.approveProposalGroup(
					proposalId: id.proposalId, month: id.month, checked: group.checked.map(\.changeId), picks: picks, fingerprint: group.shown.fingerprint, today: today
				)
			}
		)
		switch answer {
		case .applied:
			problem = nil
			settle(group.checked, as: .approved)
			if let step { decided(group.checked.count, step) }
			await load()
			return true
		case .changed(let message):
			await load()
			if self.group(id) != nil {
				groupNotices[id] = message
				groupHeldUntil[id] = .now + approvePause
			} else if let left = waiting.flatMap(\.suggestions).first(where: { ids.contains($0.id) }) {
				changedNotices[left.id] = message
				heldUntil[left.id] = .now + approvePause
			}
			return false
		case nil:
			await load()
			return false
		}
	}

	@discardableResult
	public func dismiss(_ id: SuggestionGroup.ID, decided: (_ count: Int, _ step: Int) -> Void = { _, _ in }) async -> Bool {
		guard let group = group(id), canDismiss(group) else { return false }
		let ids = group.suggestions.map(\.id)
		working.formUnion(ids)
		defer { working.subtract(ids) }
		groupProblems[id] = nil
		var step: Int?
		let done: Void? = await workspace.change(
			inline: { groupProblems[id] = $0 },
			recorded: { step = $0 },
			{ try await $0.rejectProposalChanges(proposalId: id.proposalId, changeIds: group.checked.map(\.changeId)) }
		)
		if done != nil {
			problem = nil
			groupNotices[id] = nil
			settle(group.checked, as: .rejected)
			if let step { decided(group.checked.count, step) }
		}
		await load()
		return done != nil
	}

	/// Everything still waiting in the reply, as one step.
	/// Returns how many were dismissed.
	@discardableResult
	public func dismissAll(in request: SuggestionBatch, decided: (_ count: Int, _ step: Int) -> Void = { _, _ in }) async -> Int {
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

	public func remove(_ summary: ProposalSummary, removed: (_ step: Int) -> Void = { _ in }) async -> Bool {
		guard removing.insert(summary.id).inserted else { return false }
		defer { removing.remove(summary.id) }
		problem = nil
		var step: Int?
		let done: Void? = await workspace.change(inline: { problem = $0 }, recorded: { step = $0 }, { try await $0.removeProposal(id: summary.id) })
		if done != nil, let step { removed(step) }
		await load()
		return done != nil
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

	public func canCheck(_ group: SuggestionGroup) -> Bool { !isReadOnly && !isWorking(group) }
	public func canDismiss(_ group: SuggestionGroup) -> Bool { canCheck(group) && !group.checked.isEmpty }
	public func canApprove(_ group: SuggestionGroup) -> Bool { canDismiss(group) && group.isCurrent }
	public func isWorking(_ group: SuggestionGroup) -> Bool { !working.isDisjoint(with: group.suggestions.map(\.id)) }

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
	public var linesToRead: LinesToRead {
		items.reduce(LinesToRead()) { $0.with(linesToRead(on: $1)) }
	}

	public func linesToRead(on item: SuggestionItem) -> LinesToRead {
		switch item {
		case .single(let suggestion): linesToRead(on: [suggestion.id])
		case .group(let group): linesToRead(on: group)
		}
	}

	public func linesToRead(on group: SuggestionGroup) -> LinesToRead {
		let key = "\(group.id.proposalId).\(group.id.month.year)-\(group.id.month.month)"
		let notice = groupNotices[group.id]
		return LinesToRead(
			warnings: [key: group.shown.warnings.isEmpty ? nil : group.shown.warnings.joined(separator: " ")],
			notes: [key: LinesToRead.Note([group.shown.fingerprint, notice ?? ""], says: notice ?? group.shown.title)]
		)
	}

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
