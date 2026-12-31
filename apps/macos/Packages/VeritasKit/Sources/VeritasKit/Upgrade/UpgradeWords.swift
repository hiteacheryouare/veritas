import Foundation
import VeritasCore

/// The upgrade sheet's sentences with their figures (MIG-2.4, MIG-5.4,
/// MIG-5.6).
public enum UpgradeWords {
	/// MIG-1.1: the offer after an Actual or a YNAB import, so it names neither.
	public static let offer = "We found parts of this budget that can become Veritas features, such as goals, debt paydown and savings envelopes, bill names and the Net worth card."

	/// MIG-4.3: S2b's signal states the figure its test used, with the month
	/// it is as of. It never says "now", because that figure is not this month's.
	public static func signalText(_ signal: MigrationSignal, format: MoneyFormat) -> String {
		guard signal.code == "s2b_builds",
			let held = signal.figures.first(where: { $0.name == "available_end" }),
			let stamp = signal.figures.first(where: { $0.name == "available_end_month" })
		else { return signal.text }
		let month = ReportPeriod.monthYear(Month(year: Int32(stamp.value / 100), month: UInt32(stamp.value % 100)))
		return "\(signal.text) It held \(format.currency(held.value)) at the end of \(month)."
	}

	/// MIG-4.4 and GOAL-11.2: the envelope's available for the current month,
	/// beside the target field.
	public static func holdsNow(_ amount: Int64, format: MoneyFormat) -> String {
		"Holds \(format.currency(amount)) now."
	}

	public static func kindName(_ kind: CategoryKind) -> String {
		switch kind {
		case .debtPrincipal: "debt paydown"
		case .savings: "savings"
		case .income: "income"
		case .expense: "spending"
		}
	}

	/// "2 moves between accounts, 771.00 in all, will count as debt paydown
	/// instead of spending, and 1 purchase will be flagged as misfiled."
	/// Reverting reads it the other way.
	public static func kindChange(_ change: MigrationKindChange, format: MoneyFormat, reverting: Bool) -> String {
		var parts: [String] = []
		if change.transfers > 0 {
			let amount = format.amount(change.amount)
			let moves = change.transfers == 1 ? "1 move of \(amount) between accounts" : "\(change.transfers) moves between accounts, \(amount) in all,"
			let kind = kindName(change.kind)
			let counts = reverting ? "will count as spending again instead of \(kind)" : "will count as \(kind) instead of spending"
			parts.append("\(moves) \(counts)")
		}
		if change.purchases > 0 {
			let purchases = change.purchases == 1 ? "1 purchase" : "\(change.purchases) purchases"
			let flag = reverting ? "will no longer be flagged as misfiled" : "will be flagged as misfiled"
			parts.append("\(purchases) \(flag)")
		}
		var sentence = parts.joined(separator: ", and ")
		if change.rows != change.transfers + change.purchases {
			let entries = change.rows == 1 ? "1 entry will change" : "\(change.rows) entries will change"
			sentence = sentence.isEmpty ? entries : "\(entries): \(sentence)"
		}
		return sentence.isEmpty ? "No entries will change." : sentence + "."
	}

	/// "Expenses, October 2026: 1,585.50 → 1,200.00".
	public static func effect(_ effect: MigrationEffect, format: MoneyFormat) -> String {
		let month = effect.month.map { ", \(ReportPeriod.monthYear($0))" } ?? ""
		return "\(effect.report)\(month): \(format.amount(effect.before)) → \(format.amount(effect.after))"
	}

	/// MIG-2.4's goal lines: the Goals screen, Wrapped, and the suggestion
	/// and the month it'd be reached at the current pace (DEBT-8.1, FC-6).
	public static func goalLines(_ preview: MigrationGoalPreview, format: MoneyFormat) -> [String] {
		let pace: String? = if let monthly = preview.monthly, let months = preview.monthsLeft {
			"a suggested \(format.currency(monthly)) a month for \(months == 1 ? "1 month" : "\(months) months") and the month you'd reach it at your current pace"
		} else {
			nil
		}
		if let reached = preview.reachedMonth {
			let month = ReportPeriod.monthYear(reached)
			guard let pace else { return ["The Goals screen lists it, and Wrapped counts it as a goal reached in \(month)."] }
			return ["The Goals screen lists it with \(pace).", "Wrapped counts it as a goal reached in \(month)."]
		}
		let goals = pace.map { "The Goals screen lists it with \($0)." }
			?? "The Goals screen lists it. Once it has a pace, the screen also shows the month you'd reach it."
		return [goals, "Wrapped counts it in the year it's reached."]
	}

	/// `2027-06-30` as the Mac writes a date.
	public static func day(_ text: String) -> String {
		guard let date = CivilDate.date(text) else { return text }
		return date.formatted(date: .abbreviated, time: .omitted)
	}
}
