import VeritasCore

/// The words in the close and cover dialogs (design/layouts.md §14 and §15).
public enum SplitWords {
	public static let toBudget = "To Budget"
	public static let choosePlace = "Choose an envelope"
	public static let searchPlaces = "Search envelopes"
	public static let noPlaceMatches = "No envelopes match your search"
	public static let splitEvenly = "Split Evenly"
	public static let addRow = "Add an Envelope"
	public static let removeRow = "Remove"
	public static let theRest = "the rest"
	public static let closeEnvelopeItem = "Close Envelope…"
	public static let archiveItem = "Archive"
	public static let splitItem = "Split…"
	public static let closeRow = "Close…"

	public static func title(_ job: BudgetSplitModel.Job, name: String) -> String {
		switch job {
		case .close, .closeGoal: "Close \(name)?"
		case .cover: "Cover overspending in \(name)"
		}
	}

	public static func confirm(_ job: BudgetSplitModel.Job) -> String {
		switch job {
		case .close: "Close Envelope"
		case .closeGoal: "Close Goal"
		case .cover: "Cover"
		}
	}

	/// One sentence on what closing does, for each way the balance points.
	public static func explanation(_ job: BudgetSplitModel.Job, balance: Int64) -> String {
		switch job {
		case .close where balance > 0: "Its leftover budget goes where you choose below and the envelope is archived, which hides it but leaves every transaction and past month as it is."
		case .close where balance < 0: "What it's short comes from where you choose below and the envelope is archived, which hides it but leaves every transaction and past month as it is."
		case .close: "There's nothing to move this month, so closing archives the envelope, which hides it but leaves every transaction and past month as it is."
		case .closeGoal where balance > 0: "Its leftover budget goes where you choose below and the goal closes, which archives its envelope but leaves every transaction and past month as it is."
		case .closeGoal where balance < 0: "What it's short comes from where you choose below and the goal closes, which archives its envelope but leaves every transaction and past month as it is."
		case .closeGoal: "There's nothing to move this month, so closing the goal archives its envelope and leaves every transaction and past month as it is."
		case .cover: "Budget moves from where you choose below to bring this envelope back to zero."
		}
	}

	public static func balanceLabel(_ balance: Int64) -> String {
		balance < 0 ? "Overspent" : "Left over"
	}

	public static func section(_ balance: Int64) -> String {
		balance < 0 ? "Where it comes from" : "Where it goes"
	}

	/// `change` is the place's figure before and after, written out.
	public static func change(toBudget: Bool, before: String, after: String) -> String {
		toBudget ? "\(before) → \(after)" : "Available \(before) → \(after)"
	}

	/// A place that ends below zero.
	public static func endsBelowZero(_ place: String, toBudget: Bool, amount: String) -> String {
		toBudget ? "This leaves you overbudgeted by \(amount)." : "This leaves \(place) overspent by \(amount)."
	}

	/// The rows come to more than there is.
	public static func over(_ amount: String, isShort: Bool) -> String {
		isShort ? "The amounts come to \(amount) more than it needs." : "The amounts come to \(amount) more than what's left."
	}

	public static func later(_ amount: String, months: Int, moving: Bool) -> String {
		let count = months == 1 ? "1 later month" : "\(months) later months"
		return moving
			? "\(amount) is already budgeted here in \(count), and all of it will move."
			: "\(amount) is already budgeted here in \(count), and it stays in the closed envelope unless you move it."
	}

	public static let moveLater = "Move it to"

	public static func belowZeroLater(_ month: String, amount: String) -> String {
		"Spending already dated in \(month) will leave this envelope overspent by \(amount) that month."
	}

	/// Covering a past month: the first later month a place would newly end below zero.
	public static func coverBelowZeroLater(_ place: String, toBudget: Bool, month: String, amount: String) -> String {
		toBudget ? "This cover will leave you overbudgeted by \(amount) in \(month)." : "This cover will leave \(place) overspent by \(amount) in \(month)."
	}

	/// The schedules and rules that still file into it. A tap lists them.
	public static func stillPoints(rules: Int, schedules: Int) -> String {
		let parts = [
			rules == 0 ? nil : rules == 1 ? "1 rule" : "\(rules) rules",
			schedules == 0 ? nil : schedules == 1 ? "1 scheduled item" : "\(schedules) scheduled items",
		].compactMap(\.self).joined(separator: " and ")
		return "\(parts) will still put new transactions in this envelope"
	}

	public static let stillPointsDetail = "Closing doesn't change them, so from now on they'll put transactions in a hidden envelope unless you edit them."
	public static let unnamedSchedule = "Unnamed"

	public static func ruleCount(_ count: Int) -> String {
		count == 1 ? "1 rule, on the Rules page" : "\(count) rules, on the Rules page"
	}

	public static func restoring(_ job: BudgetSplitModel.Job) -> String {
		if case .closeGoal = job { return "Reopening the goal later won't put this budget back where it was, but Undo will right after you close it." }
		return "Showing the envelope again later won't put this budget back where it was, but Undo will right after you close it."
	}

	public static func done(_ job: BudgetSplitModel.Job, name: String) -> String {
		switch job {
		case .close, .closeGoal: "Closed \(name)"
		case .cover: "Covered \(name)"
		}
	}

	/// VoiceOver's sentence for a row.
	public static func spoken(isShort: Bool, place: String, amount: String, before: String, after: String) -> String {
		isShort
			? "\(place) gives \(amount), going from \(before) to \(after)"
			: "\(place) gets \(amount), going from \(before) to \(after)"
	}

	public static func spokenRest(_ amount: String) -> String {
		"The rest is \(amount)"
	}

	/// Over the archived envelopes whose balance isn't zero.
	public static let archivedTitle = "Archived envelopes that aren't at zero"
	public static let archivedNote = "These still hold money or are overspent, from a balance they had when they were archived or a transaction added since. Closing one moves budget to bring it to zero."

	/// Deleting an envelope that has history.
	public static func hasHistoryTitle(_ name: String) -> String { "Close \(name) instead?" }
	public static func hasHistory(_ history: String) -> String {
		"It has \(history). Closing hides the envelope and keeps all of that history as it is."
	}
	public static func archiveHistoryTitle(_ name: String) -> String { "Archive \(name) instead?" }
	public static func archiveHistory(_ history: String) -> String {
		"It has \(history). Archiving hides the envelope and keeps all of that history as it is."
	}
}
