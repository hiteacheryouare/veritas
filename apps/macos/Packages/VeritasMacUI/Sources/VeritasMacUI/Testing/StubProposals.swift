#if DEBUG
import Foundation
import VeritasCore
import VeritasKit

/// The proposal inbox of a stub budget. Whatever text is imported becomes one
/// proposal with two changes; text containing "stale" makes the first change out of date,
/// and text containing "together" makes them share a card.
final class StubProposals: @unchecked Sendable {
	static let budgetId = "8c1d4e2a-6f3b-4a97-b5e0-3d9a7c2f1b64"
	static let month = Month(year: 2026, month: 11)

	private struct Entry {
		var summary: ProposalSummary
		var states: [String: ProposalChangeState]
		var isStale: Bool
		var isTogether: Bool
	}

	private let lock = NSLock()
	private var entries: [Entry] = []
	private var counter = 0

	func importText(_ text: String, source: ProposalSource) throws -> ProposalImported {
		if text.contains("another budget") {
			throw FfiError.Invalid(message: "These suggestions were made for a different budget.")
		}
		return lock.withLock {
			counter += 1
			let id = "proposal-\(counter)"
			let summary = ProposalSummary(
				id: id, title: "Groceries and Dining", source: source, receivedAt: "2026-11-15T09:30:00Z", asOf: "2026-11-15T09:00:00Z",
				total: 2, pending: 2, approved: 0, rejected: 0
			)
			entries.insert(Entry(summary: summary, states: ["c1": .pending, "c2": .pending], isStale: text.contains("stale"), isTogether: text.contains("together")), at: 0)
			return ProposalImported(proposalId: id, title: summary.title, changes: 2, change: Change(entities: [], everything: false))
		}
	}

	func summaries() -> [ProposalSummary] {
		lock.withLock { entries.map(Self.refreshed) }
	}

	var pendingChanges: UInt32 {
		lock.withLock { entries.map(Self.refreshed).reduce(0) { $0 + $1.pending } }
	}

	func detail(id: String) throws -> ProposalDetail {
		try lock.withLock {
			guard let entry = entries.first(where: { $0.summary.id == id }) else { throw FfiError.NotFound(entity: "proposal", id: id) }
			let summary = Self.refreshed(entry)
			return ProposalDetail(
				id: id, title: summary.title, source: summary.source, receivedAt: summary.receivedAt, asOf: summary.asOf,
				cards: ["c1", "c2"].map { card($0, in: entry) },
				groups: [group(checked: ["c1", "c2"], in: entry)].compactMap(\.self)
			)
		}
	}

	func group(proposalId: String, checked: [String]) -> ProposalGroup? {
		lock.withLock { entries.first { $0.summary.id == proposalId }.flatMap { group(checked: checked, in: $0) } }
	}

	private func group(checked: [String], in entry: Entry) -> ProposalGroup? {
		guard entry.isTogether, entry.states.values.allSatisfy({ $0 == .pending }) else { return nil }
		let before: Int64 = 120_000
		let after = before - (checked.contains("c1") ? 10_000 : 0) + (checked.contains("c2") ? 5_000 : 0)
		return ProposalGroup(
			month: Self.month, title: "2 budget changes for November", changeIds: ["c1", "c2"],
			toBudget: after == before ? [] : [ProposalToBudget(month: Self.month, before: before, after: after, afterTone: .income)],
			warnings: [], details: ["c1", "c2"].map { card($0, in: entry).summary }, fingerprint: checked.joined(separator: "-")
		)
	}

	func approve(proposalId: String, changeId: String, applyAnyway: Bool) throws -> ProposalApproval {
		try lock.withLock {
			guard let index = entries.firstIndex(where: { $0.summary.id == proposalId }) else { throw FfiError.NotFound(entity: "proposal", id: proposalId) }
			let entry = entries[index]
			if changeId == "c1", entry.isStale, !applyAnyway {
				return .needsConfirmation(card: card(changeId, in: entry))
			}
			entries[index].states[changeId] = .approved
			return .applied(change: Change(entities: [], everything: false))
		}
	}

	func decide(proposalId: String, changeIds: [String], _ state: ProposalChangeState) {
		lock.withLock {
			guard let index = entries.firstIndex(where: { $0.summary.id == proposalId }) else { return }
			for id in changeIds { entries[index].states[id] = state }
		}
	}

	func dismissWaiting(in proposalId: String) {
		lock.withLock {
			guard let index = entries.firstIndex(where: { $0.summary.id == proposalId }) else { return }
			entries[index].states = entries[index].states.mapValues { $0 == .pending ? .rejected : $0 }
		}
	}

	func remove(_ id: String) {
		lock.withLock { entries.removeAll { $0.summary.id == id } }
	}

	private static func refreshed(_ entry: Entry) -> ProposalSummary {
		var summary = entry.summary
		let states = Array(entry.states.values)
		summary.pending = UInt32(states.filter { $0 == .pending }.count)
		summary.approved = UInt32(states.filter { $0 == .approved }.count)
		summary.rejected = UInt32(states.filter { $0 == .rejected }.count)
		return summary
	}

	private func card(_ changeId: String, in entry: Entry) -> ProposalCard {
		let first = changeId == "c1"
		let subject = first ? "Groceries" : "Dining Out"
		return ProposalCard(
			changeId: changeId,
			op: first ? "budget.set" : "budget.move",
			summary: first
				? "Raise the November budget for Groceries from $400.00 to $500.00."
				: "Move $50.00 from Dining Out to To Budget in the November budget.",
			reason: first ? "You've spent more on groceries than you set aside in each of the last three months, so a bigger budget should fit better." : "You've had money left for dining out three months in a row, and this frees up $50.00 for something else.",
			month: Self.month,
			state: entry.states[changeId] ?? .pending,
			status: .ready,
			figures: [
				ProposalFigure(subject: subject, label: "Budgeted", before: .amount(amount: first ? 40_000 : 30_000), after: .amount(amount: first ? 50_000 : 25_000), afterTone: nil),
				ProposalFigure(subject: subject, label: "Available", before: .amount(amount: first ? 8_138 : 8_525), after: .amount(amount: first ? 18_138 : 3_525), afterTone: .available)
			],
			toBudget: [ProposalToBudget(month: Self.month, before: 120_000, after: first ? 110_000 : 125_000, afterTone: .income)],
			notes: ["The AI app didn't say which amounts it saw, so we couldn't check whether they've changed since."],
			warnings: [],
			stale: first && entry.isStale ? ["What's budgeted for Groceries was $350.00 when the AI app looked, and it's $400.00 now."] : [],
			large: [],
			approvable: true,
			rule: nil,
			ruleMatches: nil,
			transaction: nil,
			countedBefore: nil,
			fingerprint: "\(changeId)-\(entry.isStale)"
		)
	}
}
#endif
