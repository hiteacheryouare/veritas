#if DEBUG
import Foundation
import VeritasCore

/// Canned upgrade suggestions for UI tests, some of every kind: ones we're sure of, and ones to check first.
final class StubUpgrade: @unchecked Sendable {
	private let lock = NSLock()
	private var applied: [(key: String, kind: CategoryKind?)] = []
	private var dismissed: Set<String> = []
	private var offered = false
	/// Long names and seven-figure amounts, for pictures of what the rows do with them.
	var hasLongNames = false

	private var all: [MigrationSuggestion] {
		guard hasLongNames else { return Self.all }
		return Self.all.map { suggestion in
			var long = suggestion
			switch suggestion.key {
			case "goal:vacation":
				long.subjectName = "Summer trip to visit both sides of the family"
				long.proposal.target = 123_456_700
				long.signals[0].figures = [MigrationFigure(name: "target", value: 123_456_700)]
				long.availableNow = 104_250_000
				long.goalPreview = MigrationGoalPreview(reachedMonth: nil, monthly: 2_400_838, monthsLeft: 8)
			case "kind:carloan":
				long.subjectName = "Loan on the car we share with my parents"
				long.kindChange?.amount = 123_456_700
				long.effects = suggestion.effects.enumerated().map { index, effect in
					var large = effect
					(large.before, large.after) = [(294_000_000, 170_543_300), (0, 123_456_700), (4_100_000, 127_556_700)][index]
					return large
				}
			case "bill:paycheck":
				long.subjectName = "Riverside County School District payroll office"
			default: break
			}
			return long
		}
	}

	func lengthening(_ accounts: [MigrationAccount]) -> [MigrationAccount] {
		guard hasLongNames, var last = accounts.last else { return accounts }
		last.chosen.name = "Riverside Credit Union loan on the car we share"
		last.chosen.balance = -123_456_700
		return accounts.dropLast() + [last]
	}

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
			proposal: MigrationProposal(target: nil, targetDate: nil, kind: nil, displayName: nil, icon: "arrow.down.circle", nativeType: nil, nativeMeta: nil), filing: .paycheck
		),
		suggestion(
			"bill:gym", .bill, "Gym", .preTicked, signals: [signal("same_name", "Another bill is also called Gym.")],
			proposal: MigrationProposal(target: nil, targetDate: nil, kind: nil, displayName: "Gym (Health)", icon: nil, nativeType: nil, nativeMeta: nil), filing: .bill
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
		filing: BillFiling? = nil, kind: CategoryKind? = nil, goalPreview: MigrationGoalPreview? = nil, availableNow: Int64? = nil, fixedDates: Bool = false
	) -> MigrationSuggestion {
		MigrationSuggestion(
			key: key, conversion: conversion, subjectId: String(key.split(separator: ":")[1]), subjectName: name, filing: filing, confidence: confidence, foundIn: foundIn, signals: signals,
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
			all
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
				all.first { $0.key == item.key }.map {
					AppliedMigration(key: item.key, conversion: $0.conversion, subjectId: $0.subjectId, subjectName: $0.subjectName, kind: item.kind, filing: $0.filing, closed: false)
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
