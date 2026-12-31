import Foundation
import VeritasCore

/// The words on Veritas's own report cards, their gallery, their editor and the
/// fix for an envelope's kind (docs/finance/report-cards.md, RC). The core
/// sends the figures; these name them.
public enum ReportCardWords {
	// MARK: Dates and changes

	/// "December 2026" for whole months, "Dec 1 to 26" within one, "Jan 1 to Dec 26" across them.
	public static func dates(_ first: String, _ last: String, today: String = WorkspaceModel.today()) -> String {
		guard let from = Month(date: first), let through = Month(date: last) else { return "\(first) to \(last)" }
		if first == from.firstDay, last == through.lastDay { return ReportPeriod(first: from, last: through).title }
		let thisYear = Int32(today.prefix(4)) ?? through.year
		let withYear = from.year != through.year || through.year != thisYear
		if from == through, first == last || DatePreferences.format == .system {
			let start = DatePreferences.text(civil: first, withYear: withYear && first == last)
			guard first != last else { return start }
			let range = "\(start) to \(Int(last.suffix(2)) ?? 0)"
			return withYear ? "\(range), \(through.year)" : range
		}
		return "\(DatePreferences.text(civil: first, withYear: withYear)) to \(DatePreferences.text(civil: last, withYear: withYear))"
	}

	public static func dates(_ dates: CardDates) -> String { Self.dates(dates.first, dates.last) }

	/// "+83.10 from Nov 1 to 26". RC-1.5: an amount with its sign, never a percentage.
	public static func change(_ change: CardChange, format: MoneyFormat) -> String {
		let against = dates(change.first, change.last)
		guard change.amount != 0 else { return "Same as \(against)" }
		return "\(signed(change.amount, format: format)) against \(against)"
	}

	public static func signed(_ amount: Int64, format: MoneyFormat) -> String {
		(amount > 0 ? "+" : "") + format.amount(amount)
	}

	/// Under the editor's period: what the core compares it with.
	public static func comparedWith(_ dates: CardDates) -> String {
		guard let first = dates.comparedFirst, let last = dates.comparedLast else {
			return "There isn't enough history before this period to compare it with."
		}
		return "\(Self.dates(dates)), compared with \(Self.dates(first, last))"
	}

	// MARK: Figures (RC's labels)

	public static let total = "Total"
	public static let spending = "Spending"
	public static let debtPaydown = "Debt paydown"
	public static let savings = "Savings"
	public static let unreviewed = "Unreviewed transfers"
	public static let income = "Income"
	public static let expenses = "Expenses"
	public static let netProfit = "Net profit"
	public static let owed = "Owed on loans"
	public static let samePayment = "Spending in the same payment"
	/// Over the one bill the card names: the earliest unpaid, a missed one included.
	public static let nextBill = "Next to pay"
	public static let addedThisMonth = "Added this month"
	public static let budgetMoves = "Moves between budget accounts"
	public static let budgetMovesNote = "Card payments and other moves between your budget accounts aren't in the total."

	/// Measured from the end of the day before the card's dates begin.
	public static func owedChange(_ change: Int64, before first: String, format: MoneyFormat, today: String = WorkspaceModel.today()) -> String {
		let words = change == 0 ? "No change" : signed(change, format: format)
		guard let start = CivilDate.date(first), let day = Calendar.current.civil.date(byAdding: .day, value: -1, to: start).map({ CivilDate.text($0) }) else { return words }
		return "\(words) since \(dates(day, day, today: today))"
	}

	/// "(deleted) Car loan", as reports name a deleted envelope.
	public static func account(_ name: String, deleted: Bool) -> String { deleted ? "(deleted) \(name)" : name }

	/// The accounts past the three a card shows, whose amount the core adds up.
	public static func otherAccounts(_ count: Int) -> String {
		count == 1 ? "1 more account" : "\(count) more accounts"
	}

	public static func spentWith(_ amount: Int64, format: MoneyFormat) -> String {
		"Plus \(format.amount(amount)) of spending in the same payment"
	}

	public static func addedInterest(_ amount: Int64, format: MoneyFormat) -> String? {
		amount == 0 ? nil : "\(format.amount(amount)) of interest added to loans for these dates"
	}

	public static func unpaidInterest(_ amount: Int64?, format: MoneyFormat) -> String? {
		amount.map { "Plus about \(format.amount($0)) of unpaid interest" }
	}

	/// What stands under Owed on loans.
	public static func owedNotes(_ card: DebtPaydownCard, format: MoneyFormat) -> [String] {
		[card.owedChange.map { owedChange($0, before: card.dates.first, format: format) }, unpaidInterest(card.unpaidInterest, format: format)].compactMap(\.self)
	}

	public static let interestCharged = "Interest or other charges were also entered on this loan's own account."

	public static func missed(_ count: UInt32) -> String {
		count == 1 ? "1 missed" : "\(count) missed"
	}

	public static func onTrack(_ onTrack: UInt32, of dated: UInt32) -> String {
		dated == 1 ? (onTrack == 1 ? "1 goal on track" : "1 goal not on track") : "\(onTrack) of \(dated) on track"
	}

	public static func goalAmount(_ goal: GoalSummary, format: MoneyFormat) -> String {
		"\(format.amount(goal.progressAmount)) of \(format.amount(goal.target))"
	}

	public static func more(_ count: Int) -> String { "and \(count) more" }

	// MARK: Lines (RC-2.2, 3.1, 5.2, 6.4, 6.5)

	public static func unsorted(_ amount: Int64, isExpenses: Bool, format: MoneyFormat) -> String {
		"\(format.amount(amount)) of \(isExpenses ? "Expenses" : "Spending") went to accounts outside your budget, and may be debt paydown or savings."
	}

	public static func cameIn(_ amount: Int64, format: MoneyFormat) -> String {
		"\(format.amount(amount)) came in through unreviewed transfers. It isn't taken off the total."
	}

	public static func onBudgetLoan(_ amount: Int64, account: String, format: MoneyFormat) -> String {
		"\(format.amount(amount)) paid to \(account) isn't counted, because that account is on budget."
	}

	public static func uncounted(_ amount: Int64, account: String, format: MoneyFormat) -> String {
		"\(format.amount(amount)) paid to \(account) isn't counted as debt paydown."
	}

	public static func misfiled(_ amount: Int64, envelope: String, format: MoneyFormat) -> String {
		"\(format.amount(amount)) in \(envelope) counts as spending, because it isn't a transfer to a loan."
	}

	public static let sort = "Sort…"
	public static let fix = "Fix…"
	public static let moveOffBudget = "Move Off Budget…"
	public static let showTransactions = "Show"

	// MARK: Empty (RC-2.8, 6.9, 7.5, 8.6, 9.6)

	public static func empty(_ card: MoneyWentCard) -> (text: String, action: String?) {
		card.noTransactions
			? ("This budget has no transactions yet.", "Add Transaction")
			: ("\(dates(card.dates)): nothing left your budget accounts.", nil)
	}

	public static func empty(_ card: NetProfitCard) -> (text: String, action: String?) {
		card.noTransactions
			? ("This budget has no transactions yet.", "Add Transaction")
			: ("\(dates(card.dates)): no income and no expenses.", nil)
	}

	public static let importTransactions = "Import a CSV…"
	public static let noLoans = (text: "This budget has no loans.", action: "New Loan")
	public static let noBills = (text: "You have no active bills or scheduled transactions going out, and none were paid this month.", action: "New Bill")
	public static let noGoals = (text: "You have no open goals.", action: "New Goal")

	// MARK: About each card

	public static func about(_ kind: WidgetKind) -> String? {
		switch kind {
		case .moneyWent: "Spending, debt paydown and savings from your budget accounts for these dates, plus any unreviewed transfers. Moves between your budget accounts, like card payments, aren't in the total."
		case .netProfit: "Income minus expenses for these dates. It leaves out debt paydown and savings, which are in Where your money went."
		case .debtPaydown: "Transfers from your budget to your loans, in envelopes that count as debt paydown. Owed on loans can move by a different amount, because interest and other charges change it too."
		case .bills: "What's left to pay on bills and scheduled transactions by the date shown, and what you've paid on them this month. Near the end of the month, that date falls in the next one."
		case .goals: "What you've budgeted to your open goals this month, and how close each one is to its target."
		default: nil
		}
	}

	/// The gallery's line on what a card answers.
	public static func question(_ kind: WidgetKind) -> String {
		switch kind {
		case .moneyWent: "How much went to spending, savings and debt paydown?"
		case .netProfit: "Did your income cover your expenses?"
		case .debtPaydown: "How much went to debt paydown, and what do you still owe?"
		case .bills: "What's left to pay, and what comes next?"
		case .goals: "How close is each goal to its target?"
		case .netWorth: "What do you own, less what you owe?"
		case .cashFlow: "How much came in and went out of your budget accounts?"
		case .spending: "Is more going out this month than last month?"
		case .budgetAnalysis: "Did you spend what you budgeted, month by month?"
		case .customReport: "One of your own reports, on the dashboard."
		case .crossover: "When might your balances grow large enough to pay for a typical month, every month?"
		case .markdown: "Notes of your own, with headings and lists."
		case .summary: "One number: a total, an average or a share."
		case .calendar: "Which days did money come in or go out?"
		case .formula: "One number from a formula you write."
		case .sankey: "Which envelopes did your money flow through?"
		case .balanceForecast: "Where does everything entered and scheduled leave your balance?"
		case .ageOfMoney: "How long does money sit in your budget before it leaves?"
		case .monteCarlo: "How likely is your retirement plan to last?"
		}
	}

	// MARK: Reports page

	public static let explainer = "Each card answers one question about your money. Most figures open the transactions behind them when you click one, and Add Card puts another question on the page."
	public static let yourReports = "Your reports"
	public static let allReports = "All reports"
	public static let searchReports = "Search reports"
	public static let newReport = "New Report"
	public static let noReports = "Reports you make with New Report show up here."
	public static let showHidden = "Show Hidden Reports"
	public static func noMatches(_ query: String) -> String { "No reports match \"\(query)\"." }

	public static func about(_ report: StandardReport) -> String {
		switch report {
		case .netWorth: "How has what you own, less what you owe, changed?"
		case .cashFlow: "How much did your budget accounts gain or lose, and why?"
		case .spendingByCategory: "Which envelopes took the most?"
		case .incomeVsExpense: "In which months did expenses run higher than income?"
		}
	}

	public static let opening = "At the start"
	public static let closing = "At the end"
	/// ST-6.1: the opening and closing figures are the budget accounts' own balances.
	public static let budgetBalanceStart = "Budget balance at the start"
	public static let budgetBalanceEnd = "Budget balance at the end"
	public static let movedOtherwise = "The balance also changed for reasons that aren't in net cash flow, and the table lists them."
	public static func endOf(_ month: Month) -> String { "At the end of \(ReportPeriod.monthYear(month))" }
	public static let sankeyExplainer = "Everything that came in, refunds and earlier balances included, pools in the middle, and the bands to its right show where it went. Unallocated is the part that went nowhere."
	public static let aboutNetProfit = "Did your income cover your expenses, and which envelopes made the difference?"
	public static let aboutSankey = "Where did the money that came in end up?"

	// MARK: Pages of cards

	public static let page = "Page"
	public static let editLayout = "Edit Layout"
	public static let newPage = "New Page…"
	public static let renamePage = "Rename Page…"
	public static let movePageUp = "Move Page Up"
	public static let movePageDown = "Move Page Down"
	public static let deletePage = "Delete Page…"
	public static let newPageTitle = "New page"
	public static let renamePageTitle = "Rename page"
	public static let deletePageConfirm = "Delete Page"
	public static func deletePageTitle(_ name: String?) -> String { "Delete \(name ?? "this page")?" }
	public static func deletePageMessage(cards: Int) -> String? {
		switch cards {
		case 0: nil
		case 1: "Its 1 card goes with it."
		default: "Its \(cards) cards go with it."
		}
	}

	// MARK: Card menu

	public static func moreAbout(_ name: String?) -> String { name.map { "More for \($0)" } ?? "More" }
	public static let dragToMove = "Drag to move"
	public static let dragToResize = "Drag to resize"

	public static let edit = "Edit…"
	public static let duplicate = "Duplicate"
	public static let moveToPage = "Move to Page"
	public static let remove = "Remove"
	public static func removeTitle(_ name: String?) -> String { "Remove \(name ?? "this card")?" }
	public static let removeMessage = "Its settings go with it."

	// MARK: Gallery

	public static let searchResults = "Search results"
	public static let close = "Close"
	public static let closeHelp = "Close (Esc)"

	public static let addCard = "Add Card"
	public static let customize = "Customize…"
	public static let searchCards = "Search cards"
	public static let alreadyAdded = "Already on this page"
	public static func noCards(_ query: String) -> String { "No cards match \"\(query)\"." }
	public static let clearSearch = "Clear Search"

	public static func group(_ group: CardGroup) -> String {
		switch group {
		case .suggested: "Suggested"
		case .spending: "Spending"
		case .inAndOut: "Money in and out"
		case .accounts: "Accounts"
		case .billsAndGoals: "Bills and goals"
		case .lookingAhead: "Looking ahead"
		case .notesAndNumbers: "Notes and numbers"
		case .reports: "Your reports"
		}
	}

	// MARK: Editor

	public static func editing(_ name: String) -> String { "Edit \(name)" }
	public static func adding(_ name: String) -> String { "Add \(name)" }
	public static let discardTitle = "Discard your changes?"
	public static let discard = "Discard Changes"
	public static let keepEditing = "Keep Editing"
	public static let reset = "Reset"
	public static let period = "Period"

	public static func period(_ form: PeriodForm) -> String {
		switch form {
		case .thisMonth: "This month"
		case .month: "A past month"
		case .lastMonths: "The last complete months"
		case .thisYear: "This year so far"
		case .year: "A past year"
		}
	}

	public static func months(_ count: Int) -> String { count == 1 ? "1 month" : "\(count) months" }

	public static func period(_ period: CardPeriod) -> String {
		switch period {
		case .thisMonth: "This month"
		case .month(let month): ReportPeriod.monthYear(month)
		case .lastMonths(let count): count == 1 ? "Last month" : "Last \(count) months"
		case .thisYear: "This year so far"
		case .year(let year): DatePreferences.yearName(year)
		}
	}

	/// Settings an Actual card holds that Veritas draws but doesn't edit.
	public static func kept(_ keys: [String]) -> String? {
		var names: [String] = []
		for name in keys.map(kept(key:)) where !names.contains(name) { names.append(name) }
		guard !names.isEmpty else { return nil }
		return "This card also uses settings from Actual that can't be changed here: \(names.formatted(.list(type: .and)))."
	}

	static func kept(key: String) -> String {
		switch key {
		case "interval", "granularity": "how often a point is drawn"
		case "showHiddenCategories": "whether hidden envelopes count"
		case "expenseCategoryIds": "its envelopes"
		case "incomeAccountIds": "its investment accounts"
		case "safeWithdrawalRate": "the withdrawal rate"
		case "estimatedReturn": "the expected return"
		case "expectedContribution": "the monthly contribution"
		case "projectionType": "how it projects expenses"
		case "expenseAdjustmentFactor": "the share of today's expenses"
		case "queries": "the formula's data"
		case "fontSizeMode", "staticFontSize": "the text size"
		case "showTitle": "whether its title shows"
		case "topNcategories": "how many envelopes it names"
		case "categorySort": "the order of its envelopes"
		case "showPercentages": "whether it shows percentages"
		case "groupAccounts": "whether accounts are grouped"
		case "showTransfers": "whether it shows transfers"
		case "layerFrom", "layerTo": "where the flow starts and ends"
		case "monthsFromToday": "how many months ahead it looks"
		case "source": "where its figures come from"
		case "yAxisBase": "where its axis starts"
		case "divisorConditions": "what it divides by"
		case "plan": "the retirement plan"
		default: "a setting we don't know yet"
		}
	}

	public static let name = "Name"
	public static let show = "Show"
	public static let figure = "Figure"
	public static let formula = "Formula"
	public static let report = "Report"
	public static let text = "Text"
	public static let align = "Align"
	public static let showBalance = "Show the balance"
	public static let dateRange = "Dates"
	public static let from = "From"
	public static let to = "To"
	public static let year = "Year"
	public static let envelopes = "Envelopes"
	public static let filters = "Filters"

	// MARK: Report editor

	public static let newReportTitle = "New report"
	public static let enterReportName = "Enter a name for the report."
	public static let createReport = "Create Report"
	public static let totals = "Totals"
	public static let overTime = "Over time"
	public static let fixedDates = "Fixed dates"
	public static let groupBy = "Group by"
	public static let balance = "Balance"
	public static let chart = "Chart"
	public static let interval = "Interval"
	public static let sortBy = "Sort by"
	public static let showEmpty = "Show empty rows"
	public static let showOffBudget = "Show off-budget accounts"
	public static let showHiddenEnvelopes = "Show hidden envelopes"
	public static let showNoEnvelope = "Show uncategorized transactions"
	public static let includeCurrent = "Include the current interval"
	public static let trimIntervals = "Trim empty intervals"

	public static func filterCount(_ count: Int) -> String {
		switch count {
		case 0: "No filters"
		case 1: "1 filter"
		default: "\(count) filters"
		}
	}

	/// The figure a custom report leads with: its groups added up.
	public static func reportTotal(_ balance: ReportBalanceKind) -> String {
		"Total \(balance.title.lowercased())"
	}

	// MARK: Spending card's months

	public static let followsMonth = "Follow the current month"
	public static let month = "Month"
	public static let comparedMonth = "Compared with"
	public static let averageOver = "Average over"

	public static func average(_ average: SpendingAverage) -> String {
		switch average {
		case .lastMonths(let count): "The \(count) months before"
		case .yearToDate: "The year so far"
		case .allTime: "Every month before"
		}
	}

	// MARK: The report a card opens

	public static let spendingByEnvelope = "Spending by envelope"
	public static let debtByAccount = "Debt paydown by account"
	public static let savingsByEnvelope = "Savings by envelope"
	public static let notCounted = "Notes on these figures"
	public static let whereItWent = "Where your money went"
	public static let netProfitByMonth = "Net profit by month"
	public static let noEnvelope = EnvelopeWords.uncategorized

	/// Filing a payment that has no envelope (RC-4.2).
	public static func paymentTitle(_ payee: String?) -> String { payee.map { "What was the payment to \($0) for?" } ?? noEnvelopeTitle }
	public static func paymentLine(_ amount: Int64, date: String, account: String, format: MoneyFormat) -> String {
		"\(format.amount(Int64(amount.magnitude))) from \(account) on \(DatePreferences.text(civil: date))"
	}
	public static let splitLine = "This payment is one line of a split, so choose its envelope in the transaction itself."
	public static let betweenBudgetAccounts = "This is a transfer between two of your budget accounts whose other side is missing or doesn't match, so choosing an envelope can't settle it."
	public static let openTransaction = "Open Transaction…"
	public static let skip = "Skip"
	public static let nothingLeft = "Every payment here has an envelope now."

	// MARK: Fixing a kind (RC-4)

	public static func fixTitle(_ envelope: String) -> String { "What is \(envelope) for?" }

	public static func fixAmount(_ amount: Int64, dates: String, format: MoneyFormat) -> String {
		"\(format.amount(amount)) went from this envelope to accounts outside your budget, \(dates)."
	}

	public static func kind(_ kind: CategoryKind) -> (title: String, detail: String) {
		switch kind {
		case .debtPrincipal: ("Debt paydown", "Payments that bring down a loan or a debt.")
		case .savings: ("Savings", "Money you save or invest.")
		case .expense, .income: ("Spending", "Money that's gone once you pay it.")
		}
	}

	public static func reclassifies(_ count: UInt64) -> String {
		switch count {
		case 0: "No past transactions change."
		case 1: "1 past transaction changes too, in every report that includes it."
		default: "\(Int(count).formatted(.number.grouping(.automatic))) past transactions change too, in every report that includes them."
		}
	}

	public static func purchases(_ count: UInt64) -> String {
		count == 1
			? "1 other payment in this envelope isn't a transfer, so it still counts as spending. Keeping loan payments in their own envelope avoids that."
			: "\(Int(count).formatted(.number.grouping(.automatic))) other payments in this envelope aren't transfers, so they still count as spending. Keeping loan payments in their own envelope avoids that."
	}

	public static func openGoal(_ name: String) -> String {
		"\(name) is an open goal, so money that leaves it counts as spending. To count this payment as debt paydown or savings, file it under another envelope."
	}

	public static let fileUnderAnother = "File Under Another Envelope…"
	public static func step(_ index: Int, of count: Int) -> String { "\(index) of \(count)" }
	public static let saveAndContinue = "Save and Continue"
	public static let save = "Save"
	public static let cancel = "Cancel"
	public static let noEnvelopeTitle = "What was this payment for?"
	public static let envelope = "Envelope"
	public static let chooseEnvelope = "Choose an envelope"
	public static let sortedTitle = "All sorted"
}
