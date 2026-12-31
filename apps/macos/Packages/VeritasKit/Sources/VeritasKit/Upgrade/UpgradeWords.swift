import Foundation
import VeritasCore

/// The upgrade list's words (MIG-1.3, MIG-2.4, MIG-5.4), and what a Revert says first (MIG-5.6).
public enum UpgradeWords {
	public static let title = "What we can set up"
	public static let line = "We've selected the ones we're sure of."
	public static let lineWithNoneSelected = "We've left these for you to choose."
	public static let skip = "Skip"
	public static let setUpBudget = "Set Up My Budget"
	public static let dialogTitle = "Upgrade to Veritas features"
	public static let setUp = "Set Up"
	public static let nothing = "Nothing new to set up."
	public static let alreadySetUp = "Already set up"
	public static let revert = "Revert"
	public static let dismiss = "Don't Suggest Again"
	public static let suggestAgain = "Suggest Again"
	public static let showDismissed = "Show Dismissed"

	public static let foundIn = "Found in"
	public static let why = "Why"
	public static let whatChanges = "What changes"
	public static let target = "Target"
	public static let by = "by"
	public static let needsTarget = "Give it a target, or uncheck it."
	public static let exportsTarget = "Put this target in exports to Actual"
	public static let countAs = "Count it as"
	public static let accounts = "What each account is"
	public static let billExports = "An export to Actual leaves the icons out, and takes a new name only where Actual had none."
	public static let nameTaken = "Another envelope you picked as a goal has this name too. Rename one of them first."

	/// `filings` are the kinds in the Bills group, which its heading names.
	public static func group(_ group: UpgradeModel.Group, filings: Set<BillFiling> = [.bill]) -> String {
		switch group {
		case .goals: "Goals"
		case .debt: "Debt and savings"
		case .bills: capitalized(ImportWords.list(inOrder.filter(filings.contains).map { noun($0, count: 2) }))
		case .reports: "Reports"
		}
	}

	public static func more(_ count: Int) -> String { "\(count) more to check" }

	public static func details(for name: String) -> String { "Details for \(name)" }

	public static func failed(_ reason: String) -> String { "We couldn't set these up, so nothing changed. \(reason)" }

	public static func accountCount(_ count: Int) -> String { count == 1 ? "1 account" : "\(count) accounts" }

	public static func actualType(_ type: String) -> String { "Actual called it \(endWithPeriod(type))" }

	// MARK: Goals

	public static func goalsLine(makesGroup: Bool) -> String {
		makesGroup
			? "These envelopes move into a new Goals group, so reports by group change, in past months too."
			: "Envelopes that aren't in Goals yet move into it, which changes reports by group, in past months too."
	}

	public static func goalsHidden(_ group: String) -> String { "\(group) is hidden. This shows it again." }

	public static func goal(target: Int64?, by date: String?, format: MoneyFormat) -> String {
		guard let target else { return "Needs a target" }
		return "Goal of \(format.currency(target))\(date.map { " by \(day($0))" } ?? "")"
	}

	/// What the Goals screen says once it's set up (DEBT-8.1).
	public static func goalChange(_ preview: MigrationGoalPreview?, format: MoneyFormat) -> String {
		guard let monthly = preview?.monthly, let months = preview?.monthsLeft else { return "Goals lists it." }
		return "Goals lists it and suggests \(format.currency(monthly)) this month, \(months == 1 ? "the last one" : "the first of \(months)")."
	}

	// MARK: Debt and savings

	/// MIG-5.4: every change a kind makes to past figures, in the row before anything is opened.
	public static func kindChange(_ change: MigrationKindChange, format: MoneyFormat) -> String {
		var sentences: [String] = []
		if change.transfers > 0 {
			let moves = change.transfers == 1 ? "1 past move" : "\(change.transfers) past moves"
			sentences.append("\(moves) (\(format.currency(change.amount))) will count as \(kindName(change.kind)) instead of spending, in past reports too.")
		}
		let past = change.transfers == 0 ? ", in past reports too" : ""
		if change.purchases > 0 {
			let purchases = change.purchases == 1 ? "1 purchase" : "\(change.purchases) purchases"
			sentences.append("\(purchases) will be flagged as misfiled\(past).")
		}
		if change.rows != change.transfers + change.purchases {
			let entries = change.rows == 1 ? "1 entry" : "\(change.rows) entries"
			sentences.append("\(entries) will change\(sentences.isEmpty ? past : "").")
		}
		return sentences.joined(separator: " ")
	}

	public static func kindTitle(_ kind: CategoryKind) -> String {
		kind == .savings ? "Savings" : "Debt paydown"
	}

	public static func effects(in month: Month) -> String { "\(ReportPeriod.monthYear(month)) in your reports" }

	public static func figures(_ effect: MigrationEffect, format: MoneyFormat) -> String {
		"\(format.amount(effect.before)) → \(format.amount(effect.after))"
	}

	// MARK: Bills

	private static let inOrder: [BillFiling] = [.bill, .paycheck, .scheduled]

	private static func noun(_ filing: BillFiling, count: Int) -> String {
		let one = switch filing {
		case .bill: "bill"
		case .paycheck: "paycheck"
		case .scheduled: "scheduled transaction"
		}
		return count == 1 ? one : "\(one)s"
	}

	private static func capitalized(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }

	/// `counts` are the ones that change, by kind. `icons` and `names` are how many get one of each, and one can be in both.
	public static func bills(_ counts: [BillFiling: Int], icons: Int, names: Int) -> String {
		let kinds = inOrder.compactMap { filing in counts[filing].flatMap { $0 > 0 ? "\($0) \(noun(filing, count: $0))" : nil } }
		guard !kinds.isEmpty else { return "No icon or name changes chosen" }
		let isOne = counts.values.reduce(0, +) == 1
		let bills = "\(ImportWords.list(kinds)) \(isOne ? "gets" : "get")"
		if names == 0 { return "\(bills) an icon" }
		if icons == 0 { return isOne ? "\(bills) a name that tells it apart" : "\(bills) names that tell them apart" }
		return "\(bills) an icon \(isOne ? "and" : "or") a clearer name"
	}

	// MARK: Reports

	public static func report(fixedDates: Bool) -> String {
		fixedDates
			? "Becomes the Net worth card, which runs up to today instead of on fixed dates."
			: "Becomes the Net worth card, with the same figures."
	}

	public static let reportChange = "The Net worth card takes its place on Reports. Actual still shows the report."

	// MARK: Already set up

	public static func label(_ item: AppliedMigration) -> String {
		switch item.conversion {
		case .goal: "Goal"
		case .kind: kindTitle(item.kind ?? .debtPrincipal)
		case .bill:
			switch item.filing {
			case .paycheck: "Paycheck name and icon"
			case .scheduled: "Name and icon"
			case .bill, nil: "Bill name and icon"
			}
		case .report: "Net worth card"
		}
	}

	// MARK: Why

	/// Why a row is suggested, then what its sources disagree on. With two targets, each says where it came from.
	public static func why(_ suggestion: MigrationSuggestion, format: MoneyFormat) -> [String] {
		let namesSource = suggestion.signals.filter { $0.code.hasPrefix("s1") }.count > 1
		var seen = Set<String>()
		return (suggestion.signals.filter { $0.code != "s3_name" }.map { signalText($0, namingSource: namesSource, format: format) } + suggestion.conflicts)
			.filter { seen.insert($0).inserted }
	}

	/// A target in Actual, with the date it's due. Then MIG-4.3: S2b's signal states the figure its test used, with the
	/// month it is as of. It never says "now", because that figure is not this month's.
	public static func signalText(_ signal: MigrationSignal, namingSource: Bool = false, format: MoneyFormat) -> String {
		func figure(_ name: String) -> Int64? { signal.figures.first { $0.name == name }?.value }
		if signal.code.hasPrefix("s1"), let target = figure("target") {
			let source = switch namingSource ? signal.code : "" {
			case "s1_goal_def": "Actual's goal settings give a target of"
			case "s1_note", "s1_template": "The envelope's note gives a target of"
			case "s1_long_goal": "Actual's long-term goal is"
			default: "It names a target of"
			}
			return "\(source) \(format.currency(target))\(signal.date.map { ", due \(day($0))" } ?? "")."
		}
		guard signal.code == "s2b_builds", let held = figure("available_end"), let stamp = figure("available_end_month") else { return signal.text }
		let month = ReportPeriod.monthYear(Month(year: Int32(stamp / 100), month: UInt32(stamp % 100)))
		return "\(signal.text) It held \(format.currency(held)) at the end of \(month)."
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

	/// "2 moves between accounts, 771.00 in all, will count as spending again instead of debt paydown, and 1 purchase
	/// will no longer be flagged as misfiled."
	public static func kindRevert(_ change: MigrationKindChange, format: MoneyFormat) -> String {
		var parts: [String] = []
		if change.transfers > 0 {
			let amount = format.amount(change.amount)
			let moves = change.transfers == 1 ? "1 move of \(amount) between accounts" : "\(change.transfers) moves between accounts, \(amount) in all,"
			parts.append("\(moves) will count as spending again instead of \(kindName(change.kind))")
		}
		if change.purchases > 0 {
			let purchases = change.purchases == 1 ? "1 purchase" : "\(change.purchases) purchases"
			parts.append("\(purchases) will no longer be flagged as misfiled")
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

	/// Turn into Goal's lines: the Goals screen, Wrapped, and the suggestion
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
