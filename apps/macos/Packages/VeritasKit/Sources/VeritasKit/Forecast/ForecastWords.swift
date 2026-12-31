import Foundation
import VeritasCore

/// The sentences the Forecast and What-ifs pages build from the core's
/// records. Amounts are formatted, never computed.
public struct ForecastWords: Sendable {
	public let names: BudgetNames
	public let goals: [GoalSummary]
	public let format: MoneyFormat

	public init(names: BudgetNames = .empty, goals: [GoalSummary] = [], format: MoneyFormat) {
		self.names = names
		self.goals = goals
		self.format = format
	}

	// MARK: What-if events

	/// "Vacation: −$2,000.00 on March 10, 2027, Checking".
	public func sentence(_ change: ScenarioChange) -> String {
		switch change {
		case .oneTime(let date, let accountID, let categoryID, let amount):
			return labeled(category(categoryID), "\(signed(amount)) on \(Self.day(date)), \(account(accountID))")
		case .recurring(let start, let endMonth, let cadence, let accountID, let categoryID, let amount):
			let span = endMonth.map { "from \(Self.day(start)) through \(ReportPeriod.monthYear($0))" } ?? "from \(Self.day(start))"
			return labeled(category(categoryID), "\(signed(amount)) \(Self.cadence(cadence)) \(span), \(account(accountID))")
		case .categoryPercent(let categoryID, let percentBp, let startMonth, let endMonth):
			return labeled(category(categoryID) ?? Self.missingCategory, "\(percent(percentBp)) \(Self.span(startMonth, endMonth))")
		case .incomeChange(let accountID, let categoryID, let change, let startMonth, let endMonth):
			let size = switch change {
			case .amount(let amount): "\(signed(amount)) a month"
			case .percent(let percentBp): percent(percentBp)
			}
			let name = categoryID == nil ? "All income" : category(categoryID) ?? Self.missingCategory
			return labeled(name, "\(size) \(Self.span(startMonth, endMonth)), \(account(accountID))")
		case .goalContribution(let goalID, let amount, let startMonth, let endMonth):
			let name = goals.first { $0.id == goalID }?.name ?? "Missing goal"
			return labeled(name, "\(signed(amount)) a month \(Self.span(startMonth, endMonth))")
		}
	}

	static let missingCategory = "Missing envelope"

	/// What else goes when a what-if is deleted, and that Undo brings it back.
	public static func deleteConsequence(events: Int) -> String {
		switch events {
		case 0: "It has no events yet, and Undo brings it back."
		case 1: "Its event goes too, and Undo brings both back."
		default: "Its \(events) events go too, and Undo brings it all back."
		}
	}

	private func labeled(_ name: String?, _ rest: String) -> String {
		name.map { "\($0): \(rest)" } ?? rest
	}

	private func account(_ id: String) -> String {
		names.account(id) ?? "Missing account"
	}

	private func category(_ id: String?) -> String? {
		guard let id else { return nil }
		return names.category(id) ?? Self.missingCategory
	}

	/// `+$500.00`, `−$2,000.00`: a what-if names its direction with its sign.
	public func signed(_ amount: Int64) -> String {
		let text = format.currency(amount)
		return amount > 0 ? "+" + text : text
	}

	/// "every month", "every 2 weeks".
	static func cadence(_ cadence: ScenarioCadence) -> String {
		switch cadence {
		case .everyMonths(let count): count == 1 ? "every month" : "every \(count) months"
		case .everyWeeks(let count): count == 1 ? "every week" : "every \(count) weeks"
		}
	}

	static func span(_ start: Month, _ end: Month?) -> String {
		guard let end else { return "from \(ReportPeriod.monthYear(start))" }
		return "from \(ReportPeriod.monthYear(start)) through \(ReportPeriod.monthYear(end))"
	}

	/// `+10%`, `−2.5%`, `+2,5%` in a comma-decimal budget.
	public func percent(_ basisPoints: Int64) -> String {
		let sign = basisPoints < 0 ? MoneyFormat.minus : "+"
		return "\(sign)\(Self.percentDigits(basisPoints, decimalSeparator: format.decimalSeparator))%"
	}

	/// `1000` reads `10` and `250` reads `2.5`, unsigned, with no trailing
	/// zeros: the digits a percent shows and its field opens on.
	public static func percentDigits(_ basisPoints: Int64, decimalSeparator: String) -> String {
		let magnitude = basisPoints.magnitude
		let whole = magnitude / 100
		let fraction = magnitude % 100
		guard fraction > 0 else { return "\(whole)" }
		let digits = fraction % 10 == 0 ? "\(fraction / 10)" : String(format: "%02d", fraction)
		return "\(whole)\(decimalSeparator)\(digits)"
	}

	/// "March 10, 2027".
	public static func day(_ text: String) -> String {
		CivilDate.date(text)?.formatted(.dateTime.month(.wide).day().year()) ?? text
	}

	/// "Mar 10, 2027".
	public static func shortDay(_ text: String) -> String {
		DatePreferences.text(civil: text)
	}

	// MARK: The page

	/// FC-4.3: a range drawn from the budget's lowest and highest months isn't a measure of past misses.
	public static func explainer(_ method: ForecastBandMethod) -> String? {
		switch method {
		case .residuals: "The line is where your net worth heads if your income, bills and spending carry on as they have. One month ahead, 8 in 10 past forecasts of what your envelopes take in and spend would have landed inside the shaded band. Further out, we widen it by estimate."
		case .noHistory: nil
		case .range: "The line is where your net worth heads if your income, bills and spending carry on as they have. There aren't enough past months to check it against yet, so the shaded band is only a rough guide, taken from your lowest and highest months, and it widens the further out it goes."
		}
	}
	/// FC-4.3: only a range measured from past misses is a likely one.
	public static func rangeLabel(_ method: ForecastBandMethod) -> String { method == .residuals ? "Likely range" : "Rough range" }
	public static let doubleCounts = "May be counted twice"
	public static let envelopeCountedTwiceCaption = [
		"Its typical month and a bill, paycheck or scheduled transaction in this envelope are both forecast, and may be the same money.",
		"If the typical month is other money, there's nothing to change."
	].joined(separator: " ")

	public static func envelopeCountedTwiceSpoken(_ name: String) -> String {
		"\(name) may be counted twice. \(envelopeCountedTwiceCaption)"
	}

	public static func countedTwice(_ twice: LoanCountedTwice) -> String {
		"\(twice.loanName) and \(billName(twice))"
	}

	public static func countedTwiceCaption(_ twice: LoanCountedTwice) -> String {
		let isScheduled = twice.filing == .scheduled
		let both = "The forecast takes out both the payment in Loan Details and this \(isScheduled ? "scheduled transaction" : "bill")."
		let cure = if twice.isSplit {
			"If one of its lines is this loan's payment, open it and set that line to \(twice.loanName)."
		} else if isScheduled {
			"If it's this loan's payment, open it, choose Move money and pick \(twice.loanName) under To."
		} else {
			"If the bill is this loan's payment, open it and set Pay to \(twice.loanName)."
		}
		return "\(both) \(cure)"
	}

	public static func countedTwiceSpoken(_ twice: LoanCountedTwice) -> String {
		"\(countedTwice(twice)) may be counted twice. \(countedTwiceCaption(twice))"
	}

	public static func openBillSpoken(_ twice: LoanCountedTwice) -> String {
		"\(BillWords.open(twice.filing)), \(billName(twice))"
	}

	private static func billName(_ twice: LoanCountedTwice) -> String {
		twice.billName.isEmpty ? BillWords.unnamed(twice.filing) : twice.billName
	}

	public static let noHistory = "No history yet"
	public static let noHistoryMessage = "The forecast starts once you have one full month of transactions."
	public static let addWhatIf = "New What-If"
	public static let whatIfsExplainer = "A what-if tries out one change, like a raise or a big purchase, against your forecast without touching your budget."
	public static let compare = "Compare"
	public static let stopComparing = "Stop Comparing"
	public static let editEvents = "Edit Events…"
	public static let addEvent = "Add Event…"

	public static func netWorth(in month: Month) -> String { "Net worth in \(ReportPeriod.monthYear(month))" }

	public func lowest(_ month: ForecastMonth) -> String {
		"Lowest in \(ReportPeriod.monthYear(month.month)), at \(format.currency(month.netWorth))."
	}

	public static func belowZero(_ month: ForecastMonth) -> String {
		"Net worth heads below zero in \(ReportPeriod.monthYear(month.month))."
	}

	/// "+$1,200.00 to net worth by November 2027": what a what-if does, from the core.
	public func effect(_ horizon: ForecastHorizon) -> String? {
		horizon.netWorthDifference.map { "\(signed($0)) to net worth by \(ReportPeriod.monthYear(horizon.month))" }
	}

	public static func more(_ count: Int) -> String { "and \(count) more" }

	public static func inThePast(_ count: Int) -> String {
		count == 1 ? "1 event in the past, left out" : "\(count) events in the past, left out"
	}

	// MARK: Forecast lists

	/// "Checking → Rent": the account, then the category or the other
	/// account. Income reads the other way, as on the Bills screen.
	public func route(_ flow: ForecastFlow, accounts: [ForecastAccount]) -> String {
		let other = flow.categoryName ?? flow.counterpartAccountId.flatMap { id in accounts.first { $0.accountId == id }?.name }
		guard let other else { return flow.accountName }
		let receives = flow.kind == .income || (flow.kind == .transfer && flow.amount > 0)
		return receives ? "\(other) → \(flow.accountName)" : "\(flow.accountName) → \(other)"
	}

	/// DEBT-2.2 and DEBT-2.6: the payment covers less than its interest and
	/// escrow, and the difference isn't recorded.
	public func shortfall(_ item: ForecastShortfall) -> String {
		"\(item.loanName), \(Self.day(item.date)): the payment is \(format.currencyMagnitude(item.uncovered)) short of its interest and escrow, and the difference isn't recorded."
	}

	/// The last lines of Details: what the band is, then what the forecast leaves out.
	/// With a valued account, VAL-7.2's note says how value changes count, so they aren't named here.
	public static func limits(_ band: ForecastBandMethod, valuedAccounts: Bool = false) -> [String] {
		let estimate = "Past one month, the band is an estimate. Bills and paychecks count at their expected amounts, and a big cost with no bill can fall outside it."
		let leftOut = valuedAccounts
			? "Market returns and inflation are left out unless a what-if adds them."
			: "Market returns, inflation and changes in what things are worth are left out unless a what-if adds them."
		return band == .noHistory ? [leftOut] : [estimate, leftOut]
	}

	/// "+$1,200.00" or "−$300.00": a what-if's difference from the baseline, as the
	/// core sends it.
	public func difference(_ amount: Int64) -> String {
		signed(amount)
	}

	/// The range's two ends, for a summary too narrow for one line.
	public func bandLines(_ horizon: ForecastHorizon) -> [String] {
		guard let low = horizon.bandLow, let high = horizon.bandHigh else { return [] }
		return [format.currency(low), "to \(format.currency(high))"]
	}

	/// "$30,100.00 to $33,900.00", the band at a horizon. `nil` with no history.
	public func band(_ horizon: ForecastHorizon) -> String? {
		guard let low = horizon.bandLow, let high = horizon.bandHigh else { return nil }
		return "\(format.currency(low)) to \(format.currency(high))"
	}
}
