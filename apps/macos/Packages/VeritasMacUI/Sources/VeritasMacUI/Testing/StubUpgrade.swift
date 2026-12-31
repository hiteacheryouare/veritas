#if DEBUG
import Foundation
import VeritasCore

/// Canned upgrade suggestions for UI tests, some of every kind: ones we're sure of, and ones to check first.
final class StubUpgrade: @unchecked Sendable {
	private let lock = NSLock()
	private var applied: [(key: String, kind: CategoryKind?)] = []
	private var dismissed: Set<String> = []
	private var offered = false

	private static let all: [MigrationSuggestion] = [
		suggestion(
			"goal:vacation", .goal, "Vacation", .preTicked, foundIn: "The envelope's note in Actual",
			signals: [MigrationSignal(code: "s1_template", text: "It names a target.", figures: [MigrationFigure(name: "target", value: 300_000)], date: "2027-06-30")],
			proposal: MigrationProposal(target: 300_000, targetDate: "2027-06-30", kind: nil, displayName: nil, icon: nil, nativeType: nil, nativeMeta: nil),
			goalPreview: MigrationGoalPreview(reachedMonth: nil, monthly: 22_500, monthsLeft: 8), availableNow: 120_000
		),
		suggestion(
			"goal:home", .goal, "Home repairs", .shown, foundIn: "Your budget history",
			signals: [signal("s2_steady", "You budgeted for it in 8 of the last 12 months and never spent from it.")], availableNow: 44_000
		),
		suggestion(
			"kind:carloan", .kind, "Car Loan", .preTicked, foundIn: "Your moves to Car loan",
			signals: [signal("transfers", "All 12 of its entries in the last 12 months are moves to Car loan, a debt.")],
			proposal: MigrationProposal(target: nil, targetDate: nil, kind: .debtPrincipal, displayName: nil, icon: nil, nativeType: nil, nativeMeta: nil),
			kind: .debtPrincipal
		),
		suggestion(
			"bill:paycheck", .bill, "Paycheck", .preTicked, signals: [signal("income", "It brings money in.")],
			proposal: MigrationProposal(target: nil, targetDate: nil, kind: nil, displayName: nil, icon: "arrow.down.circle", nativeType: nil, nativeMeta: nil)
		),
		suggestion(
			"bill:gym", .bill, "Gym", .preTicked, signals: [signal("same_name", "Another bill is also called Gym.")],
			proposal: MigrationProposal(target: nil, targetDate: nil, kind: nil, displayName: "Gym (Health)", icon: nil, nativeType: nil, nativeMeta: nil)
		),
		suggestion(
			"report:networth", .report, "Net worth 2026", .shown, foundIn: "Your report \"Net worth 2026\"",
			signals: [signal("equal", "It matches your net worth to the cent, account by account, on 3 dates.")], fixedDates: true
		)
	]

	private static func signal(_ code: String, _ text: String) -> MigrationSignal {
		MigrationSignal(code: code, text: text, figures: [], date: nil)
	}

	private static func suggestion(
		_ key: String, _ conversion: MigrationConversion, _ name: String, _ confidence: MigrationConfidence, foundIn: String = "", signals: [MigrationSignal],
		proposal: MigrationProposal = MigrationProposal(target: nil, targetDate: nil, kind: nil, displayName: nil, icon: nil, nativeType: nil, nativeMeta: nil),
		kind: CategoryKind? = nil, goalPreview: MigrationGoalPreview? = nil, availableNow: Int64? = nil, fixedDates: Bool = false
	) -> MigrationSuggestion {
		MigrationSuggestion(
			key: key, conversion: conversion, subjectId: String(key.split(separator: ":")[1]), subjectName: name, confidence: confidence, foundIn: foundIn, signals: signals,
			proposal: proposal, conflicts: [], blocked: nil, blockedBy: nil, effects: kind.map(effects) ?? [], kindChange: kind.map(change), goalPreview: goalPreview,
			availableNow: availableNow, targetInActual: false, makesGoalsGroup: false, hiddenGoalsGroup: nil, fixedDates: fixedDates, dismissed: false
		)
	}

	private static func change(_ kind: CategoryKind) -> MigrationKindChange {
		MigrationKindChange(rows: 12, transfers: 12, amount: 300_000, purchases: 0, kind: kind)
	}

	private static func effects(_ kind: CategoryKind) -> [MigrationEffect] {
		let month = Month(year: 2026, month: 10)
		return [
			MigrationEffect(report: "Spending", month: month, before: 294_000, after: 269_000),
			MigrationEffect(report: kind == .savings ? "Savings" : "Debt paydown", month: month, before: 0, after: 25_000),
			MigrationEffect(report: "Net profit", month: month, before: 41_000, after: 66_000)
		]
	}

	static func goalOffer(name: String) -> GoalOffer {
		GoalOffer(
			name: name,
			refusal: nil,
			target: 300_000,
			targetDate: "2027-06-30",
			otherSources: [],
			available: 120_000,
			movedOffBudget: 0,
			targetInActual: false,
			makesGoalsGroup: false,
			hiddenGoalsGroup: nil,
			preview: MigrationGoalPreview(reachedMonth: nil, monthly: 22_500, monthsLeft: 8)
		)
	}

	func suggestions() -> [MigrationSuggestion] {
		lock.withLock {
			Self.all
				.filter { suggestion in !applied.contains { $0.key == suggestion.key } }
				.map { suggestion in
					var copy = suggestion
					copy.dismissed = dismissed.contains(suggestion.key)
					return copy
				}
		}
	}

	func preview(_ selection: MigrationSelection) -> [MigrationSuggestion] {
		let shown = suggestions()
		return selection.items.compactMap { item in
			guard var suggestion = shown.first(where: { $0.key == item.key }) else { return nil }
			if let kind = item.edits.kind {
				suggestion.proposal.kind = kind
				suggestion.kindChange = Self.change(kind)
				suggestion.effects = Self.effects(kind)
			}
			return suggestion
		}
	}

	func apply(_ selection: MigrationSelection) {
		lock.withLock { applied += selection.items.map { item in (item.key, item.key.hasPrefix("kind:") ? item.edits.kind ?? .debtPrincipal : nil) } }
	}

	func appliedItems() -> [AppliedMigration] {
		lock.withLock {
			applied.compactMap { item in
				Self.all.first { $0.key == item.key }.map {
					AppliedMigration(key: item.key, conversion: $0.conversion, subjectId: $0.subjectId, subjectName: $0.subjectName, kind: item.kind, closed: false)
				}
			}
		}
	}

	func revert(_ key: String, confirmed: Bool) -> MigrationRevert {
		if key.hasPrefix("kind:"), !confirmed {
			return .confirmKind(change: Self.change(.debtPrincipal), effects: [], replaces: nil)
		}
		lock.withLock { applied.removeAll { $0.key == key } }
		return .reverted(change: Change(entities: [], everything: true), notes: [])
	}

	/// The stub stands in for an imported budget, so the offer is due until
	/// it shows, while there is something to suggest.
	func isOfferDue() -> Bool {
		!lock.withLock { offered } && suggestions().contains { !$0.dismissed }
	}
	func markOffered() { lock.withLock { offered = true } }

	func setDismissed(_ key: String, _ isDismissed: Bool) {
		lock.withLock {
			if isDismissed { dismissed.insert(key) } else { dismissed.remove(key) }
		}
	}
}
#endif
