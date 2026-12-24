#if DEBUG
import Foundation
import VeritasCore
import VeritasKit

/// The proposal inbox of a stub budget. Whatever text is imported becomes one
/// proposal with two changes; text containing "stale" makes the first change out of date.
final class StubProposals: @unchecked Sendable {
	static let budgetId = "stub-budget-id"
	static let month = Month(year: 2026, month: 11)

	private struct Entry {
		var summary: ProposalSummary
		var states: [String: ProposalChangeState]
		var isStale: Bool
	}

	private let lock = NSLock()
	private var entries: [Entry] = []
	private var counter = 0

	func importText(_ text: String, source: ProposalSource) throws -> ProposalImported {
		if text.contains("another budget") {
			throw FfiError.Invalid(message: "This suggestion was made for a different budget.")
		}
		return lock.withLock {
			counter += 1
			let id = "proposal-\(counter)"
			let summary = ProposalSummary(
				id: id, title: "Groceries and Dining", source: source, receivedAt: "2026-11-15T09:30:00Z", asOf: "2026-11-15T09:00:00Z",
				total: 2, pending: 2, approved: 0, rejected: 0
			)
			entries.insert(Entry(summary: summary, states: ["c1": .pending, "c2": .pending], isStale: text.contains("stale")), at: 0)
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
				cards: ["c1", "c2"].map { card($0, in: entry) }
			)
		}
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

	func decide(proposalId: String, changeId: String, _ state: ProposalChangeState) {
		lock.withLock {
			guard let index = entries.firstIndex(where: { $0.summary.id == proposalId }) else { return }
			entries[index].states[changeId] = state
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
			reason: first ? "Groceries ran over in each of the last three months." : "Dining out was under budget in the last three months.",
			month: Self.month,
			state: entry.states[changeId] ?? .pending,
			status: .ready,
			figures: [
				ProposalFigure(subject: subject, label: "Budgeted", before: .amount(amount: first ? 40_000 : 30_000), after: .amount(amount: first ? 50_000 : 25_000)),
				ProposalFigure(subject: subject, label: "Available", before: .amount(amount: first ? 8_138 : 8_525), after: .amount(amount: first ? 18_138 : 3_525))
			],
			toBudget: [ProposalToBudget(month: Self.month, before: 120_000, after: first ? 110_000 : 125_000)],
			notes: ["We couldn't check whether these amounts changed since the AI looked."],
			warnings: [],
			stale: first && entry.isStale ? ["Groceries was budgeted $400.00 when the AI read this budget. It is $450.00 now."] : [],
			large: [],
			approvable: true,
			rule: nil,
			ruleMatches: nil,
			transaction: nil,
			fingerprint: "\(changeId)-\(entry.isStale)"
		)
	}
}
#endif
