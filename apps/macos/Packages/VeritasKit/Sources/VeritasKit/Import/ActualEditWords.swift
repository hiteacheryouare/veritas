import VeritasCore

/// What importing a file edited in Actual did about each edit (EXP-6), one sentence to a line.
public enum ActualEditWords {
	public static let title = "What changed in Actual"
	public static let done = "Done"

	public static func lines(_ edits: [ActualEdit], format: MoneyFormat) -> [String] {
		edits.map { line($0, format: format) }
	}

	static func line(_ edit: ActualEdit, format: MoneyFormat) -> String {
		switch edit {
		case .targetChanged(let goal, let from, let to):
			"The target of \(goal) changed from \(format.currency(from)) to \(format.currency(to)) to match its #goal line."
		case .goalReopened(let goal):
			"We reopened \(goal), because its envelope is visible again in Actual."
		case .goalStaysClosed(let goal, let kind):
			"\(goal) stays closed, because its envelope is now \(envelope(kind))."
		case .goalLineUnreadable(let goal, let target):
			"We can't read the #goal line on \(goal), so its target stays \(format.currency(target))."
		case .severalGoalLines(let goal, let target):
			"\(goal) now has more than one #goal line, so its target stays \(format.currency(target))."
		case .goalLineNotPositive(let goal, let target):
			"The #goal line on \(goal) has an amount of zero or less, so its target stays \(format.currency(target))."
		case .envelopeUnarchived(let envelope):
			"\(envelope) is visible in Actual, so it's no longer archived."
		case .billRestarted(let bill, let filing, let account):
			"\(bill ?? unnamed(filing, account: account)) was restarted in Actual, so it isn't paused any more."
		case .billRenamed(let from, let to):
			"\(from) was renamed \(to) in Actual, so we renamed it here too."
		case .tagRenamed(let from, let to, let bucket):
			isLeftOut(bucket)
				? "#\(from) was renamed #\(to) in Actual and is still left out of tax buckets."
				: "#\(from) was renamed #\(to) in Actual and still counts toward \(TaxBuckets.name(bucket))."
		case .tagKeepsItsBucket(let from, let to, let stays, let dropped):
			keepsItsBucket(from: from, to: to, stays: stays, dropped: dropped)
		case .setAsideStays(let card, let amount, let from, let to, let month, let followsAnother, let hidden):
			followsAnother
				? afterThat(amount: format.currency(amount), from: to, to: from, month: month, hidden: hidden)
				: "A transaction on \(card) was deleted or moved off the card in Actual, so \(format.currency(amount)) \(to.map { "stays budgeted in \($0)" } ?? "stays in \(SplitWords.toBudget)") for \(ProposalWords.month(month)), and Move Budget can move it to \(place(from))." + onlyWhileShown(hidden)
		case .cardRowChanged(let card, let movedTo, let amount, let from, let to, let month, let followsAnother, let hidden):
			followsAnother
				? afterThat(amount: format.currency(amount), from: from, to: to, month: month, hidden: hidden)
				: "A transaction on \(card) was \(movedTo.map { "moved to \($0)" } ?? "changed") in Actual, and Move Budget can move \(format.currency(amount)) from \(place(from)) to \(place(to)) for \(ProposalWords.month(month)) to match it." + onlyWhileShown(hidden)
		}
	}

	private static func afterThat(amount: String, from: String?, to: String?, month: Month, hidden: [String]) -> String {
		"After that, Move Budget can move \(amount) from \(place(from)) to \(place(to)) for \(ProposalWords.month(month))." + onlyWhileShown(hidden)
	}

	private static func place(_ envelope: String?) -> String { envelope ?? SplitWords.toBudget }

	private static func onlyWhileShown(_ hidden: [String]) -> String {
		guard let last = hidden.last else { return "" }
		return hidden.count == 1
			? " \(last) is hidden, so Move Budget lists it only while View › Show Hidden Envelopes is on."
			: " \(hidden.joined(separator: " and ")) are hidden, so Move Budget lists them only while View › Show Hidden Envelopes is on."
	}

	private static func keepsItsBucket(from: String, to: String, stays: String, dropped: String) -> String {
		let renamed = "#\(from) was renamed #\(to) in Actual, but #\(to)"
		if isLeftOut(stays) {
			let bucket = TaxBuckets.name(dropped)
			return "\(renamed) was already set to Leave out, so its transactions are now left out of tax buckets instead of counting toward \(bucket). The \(bucket) total can change."
		}
		let bucket = TaxBuckets.name(stays)
		if isLeftOut(dropped) {
			return "\(renamed) already counted toward \(bucket), so its transactions now count toward \(bucket) instead of being left out. The \(bucket) total can change."
		}
		return "\(renamed) already had its own tax bucket, so its transactions count toward \(bucket), not \(TaxBuckets.name(dropped)). The totals for both can change."
	}

	private static func envelope(_ kind: CategoryKind) -> String {
		switch kind {
		case .savings: "a savings envelope"
		case .debtPrincipal: "a debt paydown envelope"
		case .income: "an income envelope"
		case .expense: "a spending envelope"
		}
	}

	private static func unnamed(_ filing: BillFiling, account: String?) -> String {
		let (noun, preposition) = switch filing {
		case .bill: ("bill", "from")
		case .paycheck: ("paycheck", "into")
		case .scheduled: ("scheduled transaction", "in")
		}
		guard let account else { return "An unnamed \(noun)" }
		return "An unnamed \(noun) \(preposition) \(account)"
	}

	private static func isLeftOut(_ bucket: String) -> Bool { bucket == "none" }
}
