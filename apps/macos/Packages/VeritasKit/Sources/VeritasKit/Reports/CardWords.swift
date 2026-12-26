import Foundation
import VeritasCore

/// The words on dashboard cards (docs/finance/statements.md ST-10.10). The
/// core sends data only; these name it. Captions live in each card's info
/// popover, never under the title.
public enum CardWords {
	public static func caption(_ card: DashboardCard) -> String? {
		switch card.content {
		case .netWorth(let range, let interval, _, _, _, _, _, _, _, _):
			if card.isFiltered { return "Only rows that match the card's filters, so this isn't your whole net worth." }
			let through = switch interval {
			case .daily, .weekly: "today"
			case .monthly, .yearly: "the end of \(Month(date: range.end).map(ReportPeriod.monthYear) ?? range.end)"
			}
			return "Assets minus liabilities across every account, closed ones included, for everything dated through \(through). Money moved between accounts on two different dates counts on the later one."
		case .sankey(_, _, _, .budgeted, _, _, _):
			return "Budgeted amounts by envelope and month, with what was left or overspent."
		case .sankey:
			return "How money moved through your envelopes, counting only rows that have one, with savings and debt envelopes treated like any other. Transfers between budget accounts show up only on cards set to include them. This isn't the Sankey report."
		case .balanceForecast(_, .trackingBudget, _, _, _, _, _, _, _, _, _, _, _):
			return "Your balance plus budgeted income and expenses, leaving out anything that isn't budgeted."
		case .balanceForecast(_, .schedules, _, _, _, _, _, _, _, _, _, let lines, _) where !lines.isEmpty:
			return forecastLinesNote
		case .balanceForecast(let range, .schedules, _, _, _, _, _, _, _, _, _, _, _):
			return "Your balance from the start of the range through \(day(range.end)), projected from every transaction entered in the range and every bill from today on. Spending and income that isn't entered or set up as a bill is left out, so your real balance will differ, and so will the Forecast page."
		case .monteCarlo(_, _, let endAge, let simulations, _):
			let runs = Int(simulations).formatted(.number.grouping(.automatic))
			let age = number(endAge)
			let caption = "This is a projection, not a promise. It runs \(runs) simulated lifetimes from a fixed starting point, so the same settings always give the same answer. Each year's return comes from the model you choose: random draws, random historical years, blocks of consecutive historical years, or replays of actual history. With random draws, inflation averages 2.5% a year with 2% variation unless you change it. With the historical models each simulated year uses that year's actual inflation. Inflation can be turned off, and then spending stays flat. The success rate is the share of simulated runs in which the money lasts to age \(age)."
			let simulated = "\(caption) \(simulationCaption)"
			guard card.config.monteCarlo?.lumpSums.isEmpty == false else { return simulated }
			return "\(simulated) \(lumpSumsCaption)"
		default:
			return caption(card.kind)
		}
	}

	public static func caption(_ kind: WidgetKind?) -> String? {
		switch kind {
		case .calendar: "All money in and out of every account, counting both sides of transfers and card payments, refunds included. This isn't Net Profit."
		case .ageOfMoney: "How old your money is when you spend it. Every deposit counts as new money, and every payment or move out of your budget accounts counts as spending."
		case .crossover: "Every envelope outside the income group, savings and debt paydown envelopes included. This isn't Net Profit's Expenses."
		case .cashFlow: "Deposits and payments in your budget accounts up to today, including refunds, starting balances and reconciliation adjustments. Transfers between accounts are left out, card payments and moves to savings or loans among them."
		case .spending: "Every row in your budget accounts that isn't in an income envelope, including rows with no envelope and transfers out of your budget, less any refunds. Each month is compared through the same day of the month, up to the 28th. This isn't Net Profit's Expenses."
		default: nil
		}
	}

	public static let moneyIn = "Money in"
	public static let moneyOut = "Money out"
	public static let moneyInLessOut = "Money in less money out"
	public static let yearsToCrossover = "Years to crossover"
	public static let noCrossover = "N/A"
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
	public static func spendingLines(mode: SpendingCardMode, compare: Month, compareTo: Month) -> (month: String, comparison: String) {
		let comparison = switch mode {
		case .singleMonth: compareTo.month == compare.month ? ReportPeriod.monthYear(compareTo) : ReportPeriod.monthName(compareTo)
		case .average: "Average"
		case .budget: "Budgeted"
		}
		let isSameMonth = mode == .singleMonth && compareTo.month == compare.month
		return (isSameMonth ? ReportPeriod.monthYear(compare) : ReportPeriod.monthName(compare), comparison)
	}

	/// ST-10.10's comparison line: the difference's size, more or less, and
	/// what it is compared with. Zero reads "Same as". The sign stays on the figure.
	public static func comparison(_ difference: Int64, mode: SpendingCardMode, compareTo: Month, averageFirst: Month?, averageLast: Month?, format: MoneyFormat) -> String {
		let against = switch mode {
		case .singleMonth: compareTo.date().map { $0.formatted(.dateTime.month(.wide)) } ?? ReportPeriod.monthYear(compareTo)
		case .budget: "budgeted so far"
		case .average: averageMonths(averageFirst, averageLast).map { "the \($0)-month average" } ?? "the average"
		}
		guard difference != 0 else { return "Same as \(against)" }
		let amount = format.amount(Int64(difference.magnitude))
		return "\(amount) \(difference > 0 ? "more" : "less") than \(against)"
	}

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
		case .toBudget: "To budget"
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
		case .categorized: "Categorized"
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
			return filtered ? "Filtered running total only, with no bills due in this range" : "No bills due in this range"
		}
		let count = scheduled == 1 ? "1 bill date included" : "\(Int(scheduled).formatted(.number.grouping(.automatic))) bill dates included"
		return filtered ? "\(count) (filtered running total)" : count
	}

	/// "From today" as Actual's card heads a range that starts today.
	public static func fromToday(_ range: WidgetRange) -> String {
		"From today: \(day(range.start)) – \(day(range.end))"
	}

	// MARK: Balance forecast lines (Actual's words)

	public static let forecastLinesNote = "Transaction filters show a running total of matches, not necessarily an account balance. Transfers between selected accounts offset each other when both sides match."
	public static let lineHeading = "Line"
	public static let lineEndingHeading = "Ending balance"
	public static let lineLowestHeading = "Lowest visible point"
	public static let noLineData = "No data"

	// MARK: Balance forecast line editor (Actual's words, ForecastSeriesEditor.tsx)

	public static let compareLines = "Compare Lines"
	public static let linesSection = "Lines"
	public static let addLine = "Add Line"
	public static let removeLine = "Remove"
	public static let linesHint = "Compare up to four lines. To combine accounts, select them in one line's filters."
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
	public static let fromTodayNote = "This range moves forward from today. Monthly points show the balance on the last included day of each month."

	// MARK: What drives this forecast (Actual's words)

	/// A panel amount as Actual's `financial-with-sign` shows it: "+" before
	/// a positive amount.
	public static func withSign(_ amount: Int64, format: MoneyFormat) -> String {
		(amount > 0 ? "+" : "") + format.amount(amount)
	}

	public static let contributorsHeading = "What drives this forecast?"
	/// Each row opens its bill, as in Actual.
	public static let contributorsNote = "Upcoming bills follow this report's range and filters, and selecting one opens it. Bill dates already recorded are left out of bill changes, and transfers between included accounts cancel out."
	public static let openingBalance = "Opening balance"
	public static let recordedNet = "Recorded transactions (net)"
	public static let scheduledNet = "Bill changes (net)"
	public static let scheduledInflows = "Bill inflows"
	public static let scheduledOutflows = "Bill outflows"
	public static let scheduleHeading = "Bill"
	public static let occurrencesHeading = "Dates"
	public static let netAmountHeading = "Net amount"
	public static let contributorsTotal = "Total"
	public static let showAllContributors = "Show All"
	public static let showTopFive = "Show Top Five"
	public static let noAccountAssigned = "No account assigned"
	public static let transferTag = "Transfer"
	public static let noContributions = "No bills in this direction."

	/// A bill's name, or Actual's words for a bill with none.
	public static func scheduleName(_ name: String) -> String {
		name.isEmpty ? "Unnamed bill" : name
	}

	public static func otherSchedules(_ count: UInt32) -> String {
		count == 1 ? "1 other bill" : "\(Int(count).formatted(.number.grouping(.automatic))) other bills"
	}

	public static func internalTransfers(_ count: UInt32) -> String {
		count == 1
			? "1 internal transfer occurrence has no net effect."
			: "\(Int(count).formatted(.number.grouping(.automatic))) internal transfer occurrences have no net effect."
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
	public static let simulationCaption = "A simulation from the plan you set, not from your recorded transactions."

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

	/// A chart axis's day: "Jun 3", or the chosen format without its year.
	public static func axisDay(_ text: String) -> String {
		CivilDate.date(text) == nil ? text : DatePreferences.text(civil: text, withYear: false)
	}

	/// An age of money point's period: its month, or the day the day or week starts.
	public static func agePeriod(_ period: String, granularity: AgeGranularity) -> String {
		if granularity == .monthly, let month = Month(date: period) { return ReportPeriod.shortMonth(month) }
		return axisDay(period)
	}
}
