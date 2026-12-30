import Foundation
import VeritasCore

/// The words on dashboard cards (docs/finance/statements.md ST-10.10). The
/// core sends data only; these name it. Captions live in each card's info
/// popover, never under the title.
public enum CardWords {
	public static func caption(_ card: DashboardCard) -> String? {
		let caption = about(card)
		guard card.isFiltered, card.kind != .netWorth, let caption else { return caption }
		return "\(caption) \(filteredCaption)"
	}

	/// ST-10.12: every card with a caption says when it's filtered.
	public static let filteredCaption = "This card counts only the transactions that match its filters."

	private static func about(_ card: DashboardCard) -> String? {
		switch card.content {
		case .netWorth(let range, let interval, _, _, _, _, _, _, _, _):
			if card.isFiltered { return filteredCaption }
			let thisMonth = Month(date: WorkspaceModel.today()) ?? Month(year: 2026, month: 1)
			let last = Month(date: range.end)
			let reachesToday = (interval == .daily || interval == .weekly) && (last ?? thisMonth) >= thisMonth
			let through = reachesToday ? "today" : "the end of \(last.map(ReportPeriod.monthYear) ?? range.end)"
			return "Assets minus liabilities across every account, closed ones included, as of \(through)."
		case .sankey(_, _, _, .budgeted, _, _, _):
			return "Budgeted amounts by envelope and month, with what was left or overspent."
		case .sankey:
			return "Money moving through your envelopes, counting only transactions that have one."
		case .balanceForecast(_, .trackingBudget, _, _, _, _, _, _, _, _, _, _, _):
			return "Your balance plus budgeted income and expenses, leaving out anything that isn't budgeted, so the real balance will differ."
		case .balanceForecast(_, .schedules, _, _, _, _, _, _, _, _, _, let lines, _) where !lines.isEmpty:
			return forecastLinesNote
		case .balanceForecast(let range, .schedules, _, _, _, _, _, _, _, _, _, _, _):
			return "Your balance through \(day(range.end)), counting only the transactions already entered for these dates and the bills, paychecks and scheduled transactions due from today on, so the real balance will differ."
		case .monteCarlo(_, _, let endAge, let simulations, _):
			let runs = Int(simulations).formatted(.number.grouping(.automatic))
			let age = number(endAge)
			let caption = "The success rate is the share of \(runs) simulated runs in which the money lasts to age \(age)."
			return "\(caption) \(simulationCaption)"
		case .crossover(_, _, _, _, _, _, _, let history, let withdrawal, let own, _, _, _):
			return crossoverCaption(withdrawal: rate(withdrawal), ownReturn: own.map(rate), pastGrowth: history.map(rate).flatMap { $0 == rate(0) || $0 == rate(-0.0) ? nil : $0 })
		default:
			return caption(card.kind)
		}
	}

	public static func caption(_ kind: WidgetKind?) -> String? {
		switch kind {
		case .calendar: "Money in and out of every account, with both sides of each transfer counted."
		case .ageOfMoney: "How long money sat in your budget before it left."
		case .cashFlow: "Money in and out of your budget accounts up to today. Transfers between accounts are left out."
		case .spending: "Money out of your budget accounts minus money in, leaving out income envelopes. Transfers out of the budget count too."
		default: nil
		}
	}

	/// "4%" or "3.5%".
	private static func rate(_ share: Double) -> String { share.formatted(.percent.precision(.fractionLength(0...2))) }

	/// ST-10.12's Crossover facts. `ownReturn` is the return the card sets. Without one the
	/// projection carries on at `pastGrowth`, how fast the balances grew, deposits included. The
	/// core's 0 also stands for growth it couldn't measure, so it's never given as a rate.
	static func crossoverCaption(withdrawal: String, ownReturn: String?, pastGrowth: String?) -> String {
		let projection = "A projection from your past balances and monthly costs, so real results will differ."
		return if let ownReturn {
			"\(projection) It uses a \(withdrawal) yearly withdrawal rate and the \(ownReturn) yearly return you set, plus any monthly contribution on this card."
		} else if let pastGrowth {
			"\(projection) It uses a \(withdrawal) yearly withdrawal rate, and your balances keep changing at their past \(pastGrowth) a year, deposits and withdrawals included, plus any monthly contribution on this card."
		} else {
			"\(projection) It uses a \(withdrawal) yearly withdrawal rate, and your balances grow only by any monthly contribution on this card."
		}
	}

	/// Under Monthly spending opened full size: how far the comparison counts (ST-10.12).
	public static let spendingComparisonNote = "When the card shows this month and it's before the 28th, the comparison counts only through the same day of the month, with a budget spread evenly over its days. Otherwise it counts in full."

	/// Under Net worth opened full size: when a transfer with two dates counts (ST-10.10).
	public static let transferDateNote = "When the two sides of a transfer have different dates, both count on the later one."

	public static let moneyIn = "Money in"
	public static let moneyOut = "Money out"
	public static let moneyInLessOut = "Money in less money out"
	public static let yearsToCrossover = "Years to crossover"
	public static let noFigure = "N/A"
	public static func days(_ days: Int64) -> String { days == 1 ? "1 day" : "\(days) days" }

	// MARK: Net worth

	public static func netWorth(filtered: Bool) -> String {
		filtered ? "Balance of matching rows" : "Net worth"
	}

	public static func assets(filtered: Bool) -> String {
		filtered ? "Positive balances" : "Assets"
	}

	public static func liabilities(filtered: Bool) -> String {
		filtered ? "Negative balances" : "Liabilities"
	}

	// MARK: Spending

	public static func spending(filtered: Bool) -> String {
		filtered ? "Selected rows" : "Everything except income envelopes"
	}

	/// The two lines' names: the month on show, and what it's compared with.
	public static func spendingLines(mode: SpendingCardMode, compare: Month, compareTo: Month, averageFirst: Month? = nil, averageLast: Month? = nil, today: String = WorkspaceModel.today()) -> (month: String, comparison: String) {
		let name = monthNamer(mode: mode, compare: compare, compareTo: compareTo, today: today)
		let comparison = switch mode {
		case .singleMonth: name(compareTo)
		case .average: averageMonths(averageFirst, averageLast).map { "\($0)-month average" } ?? "Average"
		case .budget: "Budgeted"
		}
		return (name(compare), comparison)
	}

	/// Months go by name alone only while every one of them is in this year.
	private static func monthNamer(mode: SpendingCardMode, compare: Month, compareTo: Month, today: String) -> (Month) -> String {
		let shown = mode == .singleMonth ? [compare, compareTo] : [compare]
		let isThisYear = shown.allSatisfy { $0.year == Month(date: today)?.year }
		return { isThisYear ? ReportPeriod.monthName($0) : ReportPeriod.monthYear($0) }
	}

	/// ST-10.10's comparison line: the difference's size, more or less, and
	/// what it is compared with. Zero reads "Same as". The sign stays on the figure.
	public static func comparison(_ difference: Int64, mode: SpendingCardMode, compare: Month, compareTo: Month, averageFirst: Month?, averageLast: Month?, format: MoneyFormat, today: String = WorkspaceModel.today()) -> String {
		let against: String? = switch mode {
		case .singleMonth: monthNamer(mode: mode, compare: compare, compareTo: compareTo, today: today)(compareTo)
		case .budget: "budgeted so far"
		case .average: averageMonths(averageFirst, averageLast).map { "the \($0)-month average" }
		}
		guard let against else { return nothingToAverage }
		guard difference != 0 else { return "Same as \(against)" }
		let amount = format.amount(Int64(difference.magnitude))
		return "\(amount) \(difference > 0 ? "more" : "less") than \(against)"
	}

	/// An average with no earlier month to take it from.
	public static let nothingToAverage = "No earlier months to average"

	private static func averageMonths(_ first: Month?, _ last: Month?) -> Int? {
		guard let first, let last else { return nil }
		let count = (Int(last.year) - Int(first.year)) * 12 + Int(last.month) - Int(first.month) + 1
		return count > 0 ? count : nil
	}

	// MARK: Crossover

	public static let projectedReturn = "Projected investment return"

	public static func crossoverCategories(filtered: Bool) -> String {
		filtered ? "Selected envelopes" : "All non-income envelopes"
	}

	/// The dashed line: the same categories with the card's projected expenses.
	public static func crossoverProjectedCategories(filtered: Bool) -> String {
		"\(crossoverCategories(filtered: filtered)), projected"
	}

	/// The chart's VoiceOver label, in the series' own words.
	public static func crossoverChart(crossover: Month?, filtered: Bool) -> String {
		let categories = crossoverCategories(filtered: filtered).lowercased()
		guard let crossover else { return "\(projectedReturn) against \(categories)" }
		return "\(projectedReturn) passes \(categories) in \(ReportPeriod.monthYear(crossover))"
	}

	// MARK: Sankey

	/// A node's words, or `nil` for a hidden spacer node, which is never drawn.
	public static func sankey(_ label: SankeyLabel) -> String? {
		switch label {
		case .name(let name): name
		case .budgeted: "Budgeted"
		case .availableFunds: "Available funds"
		case .fromCategory(let category): "From \(category)"
		case .toBudget: "To Budget"
		case .overbudgeted: "Overbudgeted"
		case .allAccounts: "All accounts"
		case .noPayee: "(No payee)"
		case .fromMonth(let month): "From \(ReportPeriod.monthYear(month))"
		case .forMonth(let month): "For \(ReportPeriod.monthYear(month))"
		case .overspent: "Overspent"
		case .other: "Other"
		case .hidden: nil
		}
	}

	public static func sankeyMode(_ mode: SankeyCardMode) -> String {
		switch mode {
		case .categorized: "Transactions"
		case .budgeted: "Budgeted"
		}
	}

	// MARK: Balance forecast

	public static let endingBalance = "Ending balance"
	public static let lowestBalance = "Lowest balance"
	public static let noForecast = "There's nothing for this card to project until its filters, accounts or date range take in some transactions."

	/// The line under the chart, worded as Actual words it except for the
	/// tracking budget's, which ST-10.10 replaces.
	public static func forecastFooter(source: ForecastCardSource, scheduled: UInt32, filtered: Bool) -> String {
		if source == .trackingBudget { return "Budgeted income and expenses included" }
		if scheduled == 0 {
			return filtered ? "Filtered running total only, with nothing scheduled in this range" : "Nothing scheduled in this range"
		}
		let count = scheduled == 1 ? "1 scheduled date included" : "\(Int(scheduled).formatted(.number.grouping(.automatic))) scheduled dates included"
		return filtered ? "\(count) (filtered running total)" : count
	}

	/// "From today" as Actual's card heads a range that starts today.
	public static func fromToday(_ range: WidgetRange) -> String {
		"From today: \(day(range.start)) – \(day(range.end))"
	}

	// MARK: Balance forecast lines (Actual's words)

	public static let forecastLinesNote = "Each line counts only entered and scheduled transactions, so real balances will differ. A line with transaction filters is a running total of what matches, not an account balance."
	public static let lineHeading = "Line"
	public static let lineEndingHeading = "Ending balance"
	public static let lineLowestHeading = "Lowest point"
	public static let noLineData = "Nothing in this range"

	// MARK: Balance forecast line editor (Actual's words, ForecastSeriesEditor.tsx)

	public static let compareLines = "Compare Lines"
	public static let linesSection = "Lines"
	public static let addLine = "Add Line"
	public static let removeLine = "Remove"
	public static let linesHint = "A card can compare up to four lines, and one line can combine several accounts when you select them all in its filters."
	public static let savedAccountSelection = "Saved account selection"
	public static let noAccounts = "No accounts"
	public static let clearAccountLimit = "Clear Account Limit"
	public static let noTransactionFilters = "No transaction filters"

	public static func line(_ number: Int) -> String { "Line \(number)" }

	/// "Saved account selection: Checking, Savings", or "No accounts" for an
	/// empty list.
	public static func savedAccounts(_ names: [String]) -> String {
		"\(savedAccountSelection): \(names.isEmpty ? noAccounts : names.joined(separator: ", "))"
	}

	/// Under a range that starts today, as Actual's report page notes it.
	public static let fromTodayNote = "This range moves forward with today, and each monthly point is the balance on that month's last day in the range."

	// MARK: What drives this forecast (Actual's words)

	/// A panel amount as Actual's `financial-with-sign` shows it: "+" before
	/// a positive amount.
	public static func withSign(_ amount: Int64, format: MoneyFormat) -> String {
		(amount > 0 ? "+" : "") + format.amount(amount)
	}

	public static let contributorsHeading = "What makes up this balance?"
	/// Each row opens its bill, as in Actual.
	public static let contributorsNote = "Bills, paychecks and scheduled transactions follow this report's range and filters, and clicking one opens it. A date that's already been entered counts once, under entered transactions, and transfers between the included accounts cancel out."
	public static let openingBalance = "Opening balance"
	public static let recordedNet = "Entered transactions (net)"
	public static let scheduledNet = "Scheduled (net)"
	public static let scheduledInflows = "Coming in"
	public static let scheduledOutflows = "Going out"
	public static let scheduleHeading = "Name"
	public static let occurrencesHeading = "Dates"
	public static let netAmountHeading = "Net amount"
	public static let contributorsTotal = "Total"
	public static let showAllContributors = "Show All"
	public static let showTopFive = "Show Top Five"
	public static let noAccountAssigned = "No account assigned"
	public static let transferTag = "Transfer"
	public static let noContributions = "None in this range."

	/// A bill's name, or Actual's words for a bill with none.
	public static func scheduleName(_ name: String) -> String {
		name.isEmpty ? "Unnamed" : name
	}

	public static func otherSchedules(_ count: UInt32) -> String {
		count == 1 ? "1 other" : "\(Int(count).formatted(.number.grouping(.automatic))) others"
	}

	public static func internalTransfers(_ count: UInt32) -> String {
		count == 1
			? "1 transfer date between the included accounts cancels out."
			: "\(Int(count).formatted(.number.grouping(.automatic))) transfer dates between the included accounts cancel out."
	}

	// MARK: Formula

	/// What the formula card shows: the result, or Actual's own error text.
	/// A number shows at the currency's places, as Actual's card does; a NaN
	/// or infinite one shows nothing.
	public static func formula(_ value: FormulaValue, format: MoneyFormat) -> (text: String, isError: Bool) {
		switch value {
		case .number(let number): (format.number(number) ?? "", false)
		case .text(let text): (text, false)
		case .boolean(let flag): (flag ? "true" : "false", false)
		case .empty: ("", false)
		case .error(let error): (error.message, true)
		}
	}

	// MARK: Monte Carlo

	/// "85%" or "85.3%": the core's figure, already to one decimal, as Actual
	/// writes a number into text, without rounding it again.
	public static func successRate(_ percent: Double) -> String {
		percent.isFinite ? "\(number(percent))%" : ""
	}

	public static func successRateLabel(endAge: Double) -> String {
		"Success rate to age \(number(endAge))"
	}

	/// ST-10.10's sentence on every Monte Carlo card: its words name the
	/// plan's inputs, not recorded money (Ryan, 2026-12-03).
	public static let simulationCaption = "It simulates the plan you set rather than your recorded transactions, so it isn't a promise."

	/// ST-10.10's sentence for a card with one-off withdrawals (PAR-4).
	public static let lumpSumsCaption = "One-off withdrawals are taken in the year of their age, before that year's spending, from the pot you choose first."

	/// Actual's placeholder for an unnamed one: "One-off 2".
	public static func lumpSumName(_ lumpSum: MonteCarloLumpSum, index: Int) -> String {
		lumpSum.name.isEmpty ? "One-off \(index + 1)" : lumpSum.name
	}

	/// `getMonteCarloPotLabel`: the pot's name, else "Surplus cash" or
	/// "Pot {n}" counting only the pots that aren't the surplus pot.
	public static func potLabel(_ pots: [MonteCarloPotChoice], index: Int) -> String {
		let pot = pots[index]
		if !pot.name.isEmpty { return pot.name }
		if pot.isSurplus { return "Surplus cash" }
		return "Pot \(pots[...index].filter { !$0.isSurplus }.count)"
	}

	public static let followWithdrawalOrder = "Follow the withdrawal order"

	/// "20% tax" under the flat model, "60% taxable" under bands, "Untaxed"
	/// when the lump sum carries none.
	public static func lumpSumTax(_ lumpSum: MonteCarloLumpSum, usesTaxBands: Bool) -> String {
		let share = usesTaxBands ? lumpSum.taxableFraction : lumpSum.taxRate
		guard share > 0 else { return "Untaxed" }
		let percent = share.formatted(.percent.precision(.fractionLength(0...2)))
		return usesTaxBands ? "\(percent) taxable" : "\(percent) tax"
	}

	public static func lumpSumOutsidePlan(age: Double, currentAge: Double, lastAge: Double) -> String {
		"Age \(number(age)) is outside the plan (ages \(number(currentAge)) to \(number(lastAge))), so this is never taken."
	}

	public static func lumpSumSourceLocked(pot: String?, accessAge: Double, age: Double) -> String {
		"\(pot ?? "That pot") can't be accessed until age \(number(accessAge)), so at age \(number(age)) this comes from the withdrawal order instead."
	}

	/// A number as JavaScript writes it into a string: no trailing `.0`.
	public static func number(_ value: Double) -> String {
		guard value.isFinite else { return "" }
		if value == value.rounded(), abs(value) < 1e15 { return String(Int64(value)) }
		return "\(value)"
	}

	/// "November 30, 2026" for a day, "November 2026" for a month.
	public static func day(_ text: String) -> String {
		if CivilDate.date(text) != nil { return DatePreferences.long(civil: text) }
		return Month(date: text).map(ReportPeriod.monthYear) ?? text
	}

	/// `day` where a date sits beside a figure: "Nov 30, 2026", or "Nov 2026" for a month.
	public static func shortDay(_ text: String) -> String {
		if CivilDate.date(text) != nil { return DatePreferences.text(civil: text) }
		return Month(date: text)?.date()?.formatted(.dateTime.month(.abbreviated).year()) ?? text
	}

	/// Age of money's periods: their months, or the days the days or weeks start.
	public static func agePeriods(_ periods: [String], granularity: AgeGranularity) -> [String] {
		ReportPeriod.intervals(granularity == .monthly ? periods.map { String($0.prefix(7)) } : periods)
	}
}
