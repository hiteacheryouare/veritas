#if DEBUG
import Foundation
import VeritasCore
import VeritasKit

/// Dashboards for the stub budget, with every widget type and made-up figures,
/// editable in memory so UI tests can add, move, configure and remove.
private func meta(
	name: String? = nil, timeFrame: WidgetTimeFrame? = nil, conditions: [RuleCondition] = [], mode: String? = nil,
	summary: SummaryKind? = nil, content: String? = nil, textAlign: String? = nil, formula: String? = nil, reportId: String? = nil,
	monteCarlo: MonteCarloSettings? = nil, spending: SpendingSettings? = nil
) -> WidgetConfig {
	WidgetConfig(
		name: name, timeFrame: timeFrame, conditions: conditions, conditionsOr: false, mode: mode, summary: summary?.rawValue,
		content: content, textAlign: textAlign, formula: formula, reportId: reportId, monteCarlo: monteCarlo, spending: spending
	)
}

/// A retirement plan with a house deposit at 52 from the brokerage pot and
/// an untaxed gift at 70 that follows the withdrawal order.
private let retirementPlan = MonteCarloSettings(
	lumpSums: [
		MonteCarloLumpSum(
			id: "house", name: "House deposit", age: 52, amount: 6_000_000, adjustsWithInflation: true,
			sourcePotId: "brokerage", taxRate: 0.15, taxableFraction: 0
		),
		MonteCarloLumpSum(
			id: "gift", name: "", age: 70, amount: 1_500_000, adjustsWithInflation: false,
			sourcePotId: nil, taxRate: 0, taxableFraction: 0
		)
	],
	pots: [
		MonteCarloPotChoice(id: "surplus-pot", name: "", isSurplus: true, accessAge: nil),
		MonteCarloPotChoice(id: "brokerage", name: "Brokerage", isSurplus: false, accessAge: nil),
		MonteCarloPotChoice(id: "pension", name: "", isSurplus: false, accessAge: 57)
	],
	usesTaxBands: false, currentAge: 45, targetAge: 90, lastAge: 89,
	newLumpSum: MonteCarloLumpSum(
		id: "", name: "", age: 50, amount: 1_000_000, adjustsWithInflation: true, sourcePotId: nil, taxRate: 0, taxableFraction: 0
	)
)

final class StubDashboards: @unchecked Sendable {
	static let november = Month(year: 2026, month: 11)

	/// The stub plan's run, year by year: 1,200,000.00 across a brokerage
	/// pot, a pension locked until 57 and the surplus pot, growing 5% a
	/// year (more for a better percentile), with the house deposit at 52.
	/// `runsOut` starts with 330,000.00 instead, which runs out at 79.
	static func run(_ widgetID: String, percentile: Double, runsOut: Bool = false) throws -> MonteCarloRun {
		guard widgetID == "montecarlo" else { throw FfiError.Invalid(message: "Only a Monte Carlo card has runs.") }
		let rate = 0.03 + 0.04 * percentile
		var brokerage = runsOut ? 25_000_000.0 : 80_000_000.0
		var pension = runsOut ? 8_000_000.0 : 40_000_000.0
		var ranOut = false
		var years: [MonteCarloYear] = []
		for year in UInt32(1)...45 {
			let age = 45 + Double(year) - 1
			let start = brokerage + pension
			let lumpSum = age == 52 ? 6_000_000 / 0.85 : 0
			let lumpTax = age == 52 ? lumpSum - 6_000_000 : 0
			let withdrawal = age >= 60 ? 4_500_000.0 : 0
			var fromPension = age >= 57 ? min(pension, withdrawal / 2) : 0
			var fromBrokerage = withdrawal - fromPension
			if runsOut {
				fromBrokerage = min(max(brokerage - lumpSum, 0), withdrawal - fromPension)
				if age >= 57 { fromPension += min(pension - fromPension, withdrawal - fromPension - fromBrokerage) }
			}
			let spent = fromBrokerage + fromPension
			let isShort = spent < withdrawal - 1
			let ranOutBefore = ranOut
			if isShort { ranOut = true }
			let startBrokerage = brokerage
			let startPension = pension
			brokerage -= lumpSum + fromBrokerage
			pension -= fromPension
			let growth = (brokerage + pension) * rate
			brokerage *= 1 + rate
			pension *= 1 + rate
			let end = brokerage + pension
			years.append(MonteCarloYear(
				year: year, startBalance: start.rounded(), withdrawal: spent, plannedSpending: withdrawal, spent: spent,
				growth: growth.rounded(), endBalance: end.rounded(), potBalances: [0, brokerage.rounded(), pension.rounded()],
				potStartBalances: [0, startBrokerage.rounded(), startPension.rounded()], inflation: 0.025, income: 0, incomeAmounts: [],
				incomeTax: 0, unspentIncome: 0, surplusSaved: 0, contributions: 0, potContributions: [0, 0, 0], contributionAmounts: [],
				potWithdrawals: [0, fromBrokerage, fromPension], potTaxes: [0, 0, 0], potTaxables: [0, 0, 0], taxPaid: 0,
				lumpSumWithdrawal: lumpSum.rounded(), lumpSumTax: lumpTax.rounded(), lumpSumAmounts: [age == 52 ? 6_000_000 : 0, age == 70 ? 1_500_000 : 0],
				potLumpSums: [0, lumpSum.rounded(), 0], feesPaid: 0, potFees: [0, 0, 0],
				potReturns: [nil, rate, rate], ruleExplanation: nil, minimumApplied: false,
				inaccessibleBalance: nil, afterDepletion: ranOutBefore, allocations: [], isFailure: isShort && !ranOutBefore, growthRate: rate,
				funding: isShort ? .short(spent: spent, planned: withdrawal, locked: nil) : .fromPots(spent: spent),
				lumpSumOutcome: age == 52 ? MonteCarloLumpSumOutcome(requested: 6_000_000, received: 6_000_000, short: false) : nil,
				spentVersusPlan: isShort ? .short(by: withdrawal - spent) : .asPlanned, netIncome: 0, netWithdrawal: spent,
				contributed: 0, potContributed: [0, 0, 0]
			))
		}
		let rule = MonteCarloRuleSettings(
			prosperityTriggerPct: 0.2, prosperityIncreasePct: 0.1, preservationTriggerPct: 0.2, preservationCutPct: 0.1,
			balanceThresholdMultiple: 1.5, consecutiveYears: 3, ratchetIncreasePct: 0.05, floorPct: 0.15, ceilingPct: 0.2,
			upperRateThreshold: 0.06, upperCutPct: 0.1, lowerRateThreshold: 0.04, lowerIncreasePct: 0.05
		)
		return MonteCarloRun(
			simulationIndex: UInt32((percentile * 4_999).rounded()), simulationCount: 5_000, startAge: 45, years: years,
			pots: retirementPlan.pots, lumpSumNames: retirementPlan.lumpSums.map(\.name), incomeStreamNames: [],
			hasContributions: true, rule: rule, survived: !ranOut,
			totals: MonteCarloRunTotals(
				withdrawn: years.reduce(0) { $0 + $1.withdrawal + $1.lumpSumWithdrawal },
				tax: years.reduce(0) { $0 + $1.lumpSumTax }, fees: 0, income: 0, incomeTax: 0,
				lumpSums: years.reduce(0) { $0 + $1.lumpSumWithdrawal }
			),
			cashflow: MonteCarloCashflow(
				inflow: [
					MonteCarloSeries(kind: .pot, index: 0, name: "", color: .palette(index: 0)),
					MonteCarloSeries(kind: .pot, index: 1, name: "Brokerage", color: .palette(index: 1)),
					MonteCarloSeries(kind: .pot, index: 2, name: "", color: .palette(index: 2))
				],
				outflow: [
					MonteCarloSeries(kind: .phase, index: 0, name: "", color: .palette(index: 5)),
					MonteCarloSeries(kind: .tax, index: 0, name: "", color: .negative),
					MonteCarloSeries(kind: .lumpSum, index: 0, name: "House deposit", color: .palette(index: 3))
				],
				groups: [
					MonteCarloCashflowGroup(kind: .withdrawals, series: [0, 1, 2], listMembers: true),
					MonteCarloCashflowGroup(kind: .tax, series: [4], listMembers: false),
					MonteCarloCashflowGroup(kind: .spending, series: [3], listMembers: true),
					MonteCarloCashflowGroup(kind: .lumpSums, series: [5], listMembers: true)
				],
				points: years.map { year in
					let withdrawn = year.potWithdrawals
					let amounts = [0, withdrawn[1] + year.lumpSumWithdrawal, withdrawn[2], -year.plannedSpending, -year.lumpSumTax, -year.lumpSumAmounts[0]]
					return MonteCarloCashflowPoint(
						year: year.year, age: 45 + Double(year.year) - 1, afterDepletion: year.afterDepletion, unspentIncome: 0, amounts: amounts,
						groupTotals: [amounts[0] + amounts[1] + amounts[2], amounts[4], amounts[3], amounts[5]]
					)
				}
			),
			potBalances: years.map { year in
				MonteCarloPotBalancesPoint(
					year: year.year, age: 45 + Double(year.year) - 1, afterDepletion: year.afterDepletion, balances: year.potBalances,
					total: year.endBalance
				)
			}
		)
	}

	/// The stub plan's runs, worst first, with the failures between 82 and 89.
	static func report(_ widgetID: String) throws -> MonteCarloReport {
		guard widgetID == "montecarlo" else { throw FfiError.Invalid(message: "Only a Monte Carlo card has runs.") }
		let runs = (0..<5_000).map { rank -> MonteCarloRunSummary in
			let failed = rank < 735
			return MonteCarloRunSummary(
				simulationIndex: UInt32((rank * 7_919) % 5_000),
				depletionAge: failed ? 82 + Double(rank % 8) : nil,
				endingBalance: failed ? 0 : Double(rank - 734) * 40_000,
				totalWithdrawn: 135_000_000 + Double(rank) * 9_000
			)
		}
		let histogram = (1...45).map { year -> MonteCarloDepletionBin in
			let age = 45 + Double(year) - 1
			return MonteCarloDepletionBin(age: age, count: (82.0...89.0).contains(age) ? 92 - UInt32(abs(age - 85.5) * 8) : 0)
		}
		return MonteCarloReport(
			simulationCount: 5_000, startAge: 45, runs: runs, histogram: histogram,
			failedCount: histogram.reduce(0) { $0 + $1.count }, survivedCount: 5_000 - histogram.reduce(0) { $0 + $1.count },
			earliestDepletionAge: 82, medianDepletionAge: 85, latestDepletionAge: 89,
			fan: (0...45).map { year in
				let middle = 120_000_000 + Double(year) * 1_500_000
				return MonteCarloFanPoint(
					year: UInt32(year), age: 45 + Double(year), p10: middle - Double(year) * 2_600_000, p25: middle - Double(year) * 1_300_000,
					p50: middle, p75: middle + Double(year) * 1_800_000, p90: middle + Double(year) * 3_600_000
				)
			},
			fanLines: [MonteCarloFanView.singleWorst, .worstCase, .pessimistic, .median, .optimistic].enumerated().map { offset, view in
				MonteCarloFanLine(view: view, values: (0...45).map { year in max(0, 120_000_000 + Double(year) * Double(offset - 2) * 1_400_000) })
			},
			returnModel: .normal, historyFirstYear: 1928, historyLastYear: 2025
		)
	}

	private let lock = NSLock()
	private let reports: StubReports
	let own: StubOwnCards
	private var sheets: [DashboardSheet] = []
	private var next = 0

	init(reports: StubReports, own: StubOwnCards) {
		self.reports = reports
		self.own = own
		let ytd = WidgetTimeFrame(mode: .yearToDate, start: Month(year: 2026, month: 1), end: Self.november)
		let year = WidgetTimeFrame(mode: .slidingWindow, start: Month(year: 2025, month: 12), end: Self.november)
		let six = WidgetTimeFrame(mode: .slidingWindow, start: Month(year: 2026, month: 6), end: Self.november)
		let main: [(String, WidgetKind, (Int64, Int64, Int64, Int64), WidgetConfig)] = [
			("veritas-money-went", .moneyWent, (0, -5, 4, 3), .empty),
			("veritas-net-profit", .netProfit, (4, -5, 4, 3), .empty),
			("veritas-debt-paydown", .debtPaydown, (8, -5, 4, 3), .empty),
			("veritas-bills", .bills, (0, -2, 6, 2), .empty),
			("veritas-goals", .goals, (6, -2, 6, 2), .empty),
			("salary", .summary, (0, 0, 4, 2), meta(name: "Salary YTD", timeFrame: ytd, conditions: [RuleCondition(field: .category, op: .is, value: .id(id: "paycheck"))], summary: .sum)),
			("burn", .summary, (4, 0, 4, 2), meta(name: "Average month", timeFrame: year, summary: .avgPerMonth)),
			("rate", .formula, (8, 0, 4, 2), meta(name: "Savings rate", formula: "=1-(SPENT/INCOME)")),
			("worth", .netWorth, (0, 2, 6, 3), meta(name: "Net worth", timeFrame: six, mode: "trend")),
			("flow", .cashFlow, (6, 2, 3, 3), meta(name: "Cash flow, this month")),
			("spending", .spending, (9, 2, 3, 3), meta(mode: "single-month", spending: Self.defaultSpending)),
			("calendar", .calendar, (0, 5, 4, 4), meta(name: "Calendar")),
			("age", .ageOfMoney, (4, 5, 4, 2), meta(name: "Age of money", timeFrame: six)),
			("analysis", .budgetAnalysis, (8, 5, 4, 2), meta(name: "Budget analysis", timeFrame: six)),
			("crossover", .crossover, (4, 7, 4, 2), meta(name: "Crossover point")),
			("forecast", .balanceForecast, (8, 7, 4, 2), meta()),
			("sankey", .sankey, (0, 9, 8, 3), meta( timeFrame: WidgetTimeFrame(mode: .lastMonth, start: Month(year: 2026, month: 10), end: Month(year: 2026, month: 10)), mode: "spent")),
			("notes", .markdown, (8, 9, 4, 2), meta(content: "## Budget notes\n\nPay the card **in full** every month.", textAlign: "left")),
			("future", .markdown, (8, 11, 4, 1), meta()),
			("montecarlo", .monteCarlo, (0, 12, 6, 2), meta(monteCarlo: retirementPlan)),
			("report", .customReport, (6, 12, 6, 3), meta(reportId: "spending"))
		]
		var cards = main.map { id, kind, frame, config in
			self.card(id: id, kind: kind, frame: frame, config: config)
		}
		if let index = cards.firstIndex(where: { $0.id == "future" }) {
			cards[index] = DashboardCard(id: "future", kind: nil, rawKind: "future-widget-card", x: 8, y: 11, width: 4, height: 1, config: .empty, content: .unknown(kind: "future-widget-card"))
		}
		sheets = [
			DashboardSheet(id: "main", name: "Main", cards: cards),
			DashboardSheet(id: "deep", name: "Deep dive", cards: [
				card(id: "dining", kind: .summary, frame: (0, 0, 4, 2), config: meta(name: "Dining out YTD", timeFrame: ytd, conditions: [RuleCondition(field: .category, op: .is, value: .id(id: "dining"))], summary: .sum))
			])
		]
	}

	static let defaultSpending = SpendingSettings(live: true, compare: nil, compareTo: nil, average: .lastMonths(count: 3))

	/// Veritas's own cards are read again each time, so a fix shows on all of them.
	func all() -> [DashboardSheet] {
		lock.withLock { sheets }.map { sheet in
			var sheet = sheet
			for index in sheet.cards.indices {
				if let kind = sheet.cards[index].kind, let view = own.view(kind, sheet.cards[index].config) { sheet.cards[index].content = view }
			}
			return sheet
		}
	}

	func preview(_ id: String?, _ kind: WidgetKind, _ config: WidgetConfig?) -> DashboardCard {
		let start = switch kind {
		case .spending: meta(mode: "single-month", spending: Self.defaultSpending)
		case .monteCarlo: meta(monteCarlo: retirementPlan)
		case .sankey: meta(mode: "spent")
		case .netWorth: meta(mode: "trend")
		case .summary: meta(summary: .sum)
		default: WidgetConfig.empty
		}
		return card(id: id ?? "preview", kind: kind, frame: (0, 0, 4, 3), config: config ?? start)
	}

	func duplicate(_ id: String) throws -> String {
		try lock.withLock {
			for page in sheets.indices {
				guard let card = sheets[page].cards.first(where: { $0.id == id }), let kind = card.kind else { continue }
				next += 1
				let copy = "added-\(next)"
				sheets[page].cards.append(self.card(id: copy, kind: kind, frame: (card.x, card.y + card.height, card.width, card.height), config: card.config))
				return copy
			}
			throw FfiError.NotFound(entity: "widget", id: id)
		}
	}

	func move(_ id: String, toPage page: String) throws {
		try lock.withLock {
			guard let from = sheets.firstIndex(where: { $0.cards.contains { $0.id == id } }) else { throw FfiError.NotFound(entity: "widget", id: id) }
			guard let to = sheets.firstIndex(where: { $0.id == page }) else { throw FfiError.NotFound(entity: "dashboard", id: page) }
			guard from != to, let index = sheets[from].cards.firstIndex(where: { $0.id == id }) else { return }
			var card = sheets[from].cards.remove(at: index)
			(card.x, card.y) = (0, max(sheets[to].cards.map { $0.y + $0.height }.max() ?? 0, 0))
			sheets[to].cards.append(card)
		}
	}

	func card(id: String, kind: WidgetKind, frame: (Int64, Int64, Int64, Int64), config: WidgetConfig) -> DashboardCard {
		DashboardCard(
			id: id, kind: kind, rawKind: kind.rawValue, x: frame.0, y: frame.1, width: frame.2, height: frame.3,
			config: config, content: content(kind, config), controls: Self.controls(kind, config)
		)
	}

	/// The core's table (veritas-reports widget_meta.rs `widget_controls`).
	static func controls(_ kind: WidgetKind, _ config: WidgetConfig) -> WidgetControls? {
		guard !kind.isOwn else { return nil }
		let range = switch kind {
		case .spending, .customReport, .markdown, .formula, .monteCarlo: false
		default: true
		}
		let filters: CardFilters = switch kind {
		case .crossover, .customReport, .markdown, .formula, .monteCarlo: .none
		case .budgetAnalysis: .envelopes
		default: .any
		}
		let kept = switch kind {
		case .crossover: ["safeWithdrawalRate", "estimatedReturn"]
		case .monteCarlo: ["plan"]
		default: [String]()
		}
		return WidgetControls(range: range, filters: filters, kept: kept)
	}

	func range(_ kind: WidgetKind, _ config: WidgetConfig) -> ReportPeriod? {
		guard Self.controls(kind, config)?.range == true || kind == .spending, ![.crossover, .balanceForecast].contains(kind) else { return nil }
		let november = Self.november
		guard let frame = config.timeFrame else {
			return kind == .cashFlow || kind == .calendar || kind == .spending
				? ReportPeriod(first: november, last: november)
				: ReportPeriod(first: november.adding(months: -5), last: november)
		}
		let start = frame.startMonth ?? november
		let end = frame.endMonth ?? november
		switch frame.frameMode {
		case .fixed, .full: return ReportPeriod(first: start, last: end)
		case .yearToDate: return ReportPeriod(first: Month(year: november.year, month: 1), last: november)
		case .lastYear: return ReportPeriod(first: Month(year: november.year - 1, month: 1), last: Month(year: november.year - 1, month: 12))
		case .lastMonth: return ReportPeriod(first: november.adding(months: -1), last: november.adding(months: -1))
		case .priorYearToDate: return ReportPeriod(first: Month(year: november.year - 1, month: 1), last: november.adding(months: -12))
		case .currentQuarter: return ReportPeriod(first: Month(year: 2026, month: 10), last: Month(year: 2026, month: 12))
		case .previousQuarter: return ReportPeriod(first: Month(year: 2026, month: 7), last: Month(year: 2026, month: 9))
		case .slidingWindow:
			let width = start.months(through: end)
			return ReportPeriod(first: november.adding(months: -width), last: november)
		}
	}

	func widgetRange(_ kind: WidgetKind, _ config: WidgetConfig) -> WidgetRange {
		let period = range(kind, config) ?? ReportPeriod(first: Self.november, last: Self.november)
		return WidgetRange(start: String(period.first.firstDay.prefix(7)), end: String(period.last.firstDay.prefix(7)), mode: config.timeFrame?.mode ?? "sliding-window")
	}

	func content(_ kind: WidgetKind, _ config: WidgetConfig) -> WidgetView {
		let november = Self.november
		let months = ReportPeriod(first: november.adding(months: -5), last: november).months
		if let view = own.view(kind, config) { return view }
		switch kind {
		case .moneyWent, .netProfit, .debtPaydown, .bills, .goals: return .missingReport
		case .netWorth:
			let worth = reports.netWorth(first: months[0].adding(months: -1), last: november)
			let points = worth.indices.map { index in
				NetWorthCardPoint(
					start: worth[index].month.firstDay, netWorth: worth[index].netWorth, assets: worth[index].assets, debt: worth[index].liabilities,
					change: index == 0 ? 0 : worth[index].netWorth - worth[index - 1].netWorth
				)
			}
			let series = [
				NetWorthCardSeries(accountId: "visa", name: "Credit card", points: points.map { -$0.debt }, color: 1),
				NetWorthCardSeries(accountId: "checking", name: "Checking", points: points.map(\.assets), color: 0)
			]
			return .netWorth(
				range: widgetRange(kind, config), interval: .monthly, points: points, netWorth: points.last?.netWorth ?? 0,
				change: (points.last?.netWorth ?? 0) - (points.first?.netWorth ?? 0), lowest: points.map(\.netWorth).min(), highest: points.map(\.netWorth).max(),
				hasNegative: false, accounts: ["checking", "visa"], series: series
			)
		case .cashFlow:
			return .cashFlow(range: widgetRange(kind, config), income: 387_440, expense: -310_566, change: 76_874)
		case .spending:
			let days = (1...28).map { day -> SpendingCardDay in
				let spent = Int64(day) * -11_090
				return SpendingCardDay(day: UInt32(day), compare: day <= 17 ? spent : nil, compareTo: Int64(day) * -16_494, average: Int64(day) * -14_200, budget: Double(day) * -16_100)
			}
			return .spending(mode: .singleMonth, compare: november, compareTo: november.adding(months: -1), averageFirst: nil, averageLast: nil, days: days, headlineDay: 17, difference: -91_852)
		case .sankey:
			let nodes = [
				SankeyCardNode(key: "employer", label: .name(name: "Employer"), percentage: "99.1%", color: .palette(index: 0), value: 322_400),
				SankeyCardNode(key: "paycheck", label: .name(name: "Paycheck"), percentage: "99.1%", color: .palette(index: 0), value: 322_400),
				SankeyCardNode(key: "accounts", label: .allAccounts, percentage: "100%", color: .blue, value: 325_400),
				SankeyCardNode(key: "housing", label: .name(name: "Housing and utilities"), percentage: "54.6%", color: .palette(index: 1), value: 177_600),
				SankeyCardNode(key: "everyday", label: .name(name: "Everyday"), percentage: "21.7%", color: .palette(index: 2), value: 70_590),
				SankeyCardNode(key: "everyday-other", label: .other, percentage: "8.7%", color: .gray, value: 28_380),
				SankeyCardNode(key: "rent", label: .name(name: "Rent"), percentage: "50.7%", color: .palette(index: 1), value: 165_000),
				SankeyCardNode(key: "groceries", label: .name(name: "Groceries"), percentage: "13.0%", color: .palette(index: 2), value: 42_210),
				SankeyCardNode(key: "gifts__NO_PAYEE", label: .noPayee, percentage: "0.9%", color: .palette(index: 3), value: 3_000),
				SankeyCardNode(key: "gifts__NEGATIVE", label: .name(name: "Gifts"), percentage: "0.9%", color: .palette(index: 3), value: 3_000)
			]
			let links = [
				SankeyCardLink(source: 0, target: 1, value: 322_400, folded: [], color: nil),
				SankeyCardLink(source: 1, target: 2, value: 322_400, folded: [], color: nil),
				SankeyCardLink(source: 2, target: 3, value: 177_600, folded: [], color: nil),
				SankeyCardLink(source: 2, target: 4, value: 70_590, folded: [], color: nil),
				SankeyCardLink(source: 3, target: 6, value: 165_000, folded: [], color: nil),
				SankeyCardLink(source: 4, target: 7, value: 42_210, folded: [], color: nil),
				SankeyCardLink(source: 4, target: 5, value: 28_380, folded: [SankeyFolded(name: "Dining out", value: 21_475), SankeyFolded(name: "Household", value: 6_905)], color: nil),
				SankeyCardLink(source: 8, target: 9, value: 3_000, folded: [], color: nil),
				SankeyCardLink(source: 9, target: 2, value: 3_000, folded: [], color: nil)
			]
			let shown = Month(year: 2026, month: 10)
			return .sankey(range: widgetRange(kind, config), first: shown, last: shown, mode: config.mode == "budgeted" ? .budgeted : .categorized, showPercentages: false, nodes: nodes, links: links)
		case .customReport:
			let id = config.reportId ?? "spending"
			return (try? reports.customReport(id)).map { WidgetView.customReport(report: $0) } ?? .missingReport
		case .markdown:
			return .markdown(text: config.content ?? "", align: config.textAlign)
		case .summary:
			let period = widgetRange(kind, config)
			let dining = config.conditions.first?.value == .id(id: "dining")
			let base: Double = config.conditions.isEmpty ? 2_961_80 : (dining ? 1_404_20 : 48_210_55)
			let value: Double = switch config.summaryKind {
			case .sum: dining ? -base : base
			case .avgPerMonth: config.conditions.isEmpty ? -base : base / 11
			case .avgPerYear: config.conditions.isEmpty ? -base * 12 : base
			case .avgPerTransact: -4_215
			case .percentage: 18.4
			}
			return .summary(start: period.start, end: period.end, value: value, dividend: 0, divisor: 0)
		case .calendar:
			let days = (1...november.dayCount).map { day -> CalendarDayCell in
				let income: Int64 = day == 1 || day == 15 ? 193_720 : 0
				let expense: Int64 = day > 13 ? 0 : Int64((day * 37) % 9) * 1_250
				return CalendarDayCell(date: String(format: "2026-11-%02d", day), income: income, expense: expense, incomeSize: income > 0 ? 50 : 0, expenseSize: Double(expense) / 100)
			}
			return .calendar(months: [CalendarCardMonth(start: november.firstDay, end: november.lastDay, days: days, totalIncome: 387_440, totalExpense: 211_250)])
		case .formula:
			return .formula(formula: config.formula ?? "", value: .number(value: 0.184), showTitle: true, fontSize: .dynamic, staticFontSize: 32)
		case .crossover:
			let span = ReportPeriod(first: november, last: november.adding(months: 35)).months
			let points = span.indices.map { index in
				CrossoverCardPoint(month: span[index], investmentIncome: 120_000 + Double(index) * 8_200, expenses: 380_000 + Double(index) * 900, nestEgg: 0, adjustedExpenses: nil, projection: index > 0)
			}
			return .crossover(
				start: november, end: span[span.count - 1], points: points, crossover: span.last.map { $0.adding(months: 2) },
				lastKnownBalance: 0, lastKnownMonthlyIncome: 0, lastKnownMonthlyExpenses: 0, historicalReturn: nil, withdrawalRate: 0.04, estimatedReturn: 0.05, yearsToRetire: 3.2,
				targetMonthlyIncome: nil, targetNestEgg: nil
			)
		case .budgetAnalysis:
			let budgeted: [Int64] = [452_000, 455_000, 460_000, 458_000, 462_000, 465_000]
			let spent: [Int64] = [438_820, 490_255, 610_490, 451_137, 461_844, 310_566]
			let points = months.indices.map { BudgetAnalysisPoint(month: months[$0], budgeted: budgeted[$0], spent: -spent[$0], balance: budgeted[$0] - spent[$0], overspendingAdjustment: 0) }
			return .budgetAnalysis(start: months[0].firstDay, end: november.lastDay, months: points, totalBudgeted: 2_752_000, totalSpent: -2_763_112, totalOverspendingAdjustment: 0, finalOverspendingAdjustment: 0)
		case .balanceForecast:
			let points = (1...30).map { day -> ForecastCardPoint in
				let paid: Int64 = day >= 15 ? 300_000 : 0
				let rent: Int64 = day >= 2 ? -165_000 : 0
				return ForecastCardPoint(date: String(format: "2026-11-%02d", day), balance: 812_440 + rent + paid - Int64(day) * 2_100)
			}
			let low = points.min { $0.balance < $1.balance }
			let row = { (id: String, name: String, amount: Int64, count: UInt32, transfer: Bool) in
				ForecastCardContributor(scheduleId: id, name: name, amount: amount, occurrences: count, isTransfer: transfer, isAccountless: false)
			}
			let outflows = [
				row("rent", "Rent", -165_000, 1, false), row("ira", "Move to IRA", -25_000, 1, true), row("gym", "", -4_000, 1, false),
				row("phone", "Phone", -3_500, 1, false), row("water", "Water", -3_000, 1, false),
				row("streaming", "Streaming", -1_500, 2, false), row("parking", "Parking", -1_000, 1, false)
			]
			let contributors = ForecastCardContributors(
				opening: 812_440, recorded: -63_000, scheduled: 135_000, ending: 884_440,
				inflows: ForecastCardContributorSide(rows: [row("pay", "Paycheck", 300_000, 1, false), row("interest", "Interest", 38_000, 1, false)], total: 338_000, rest: nil),
				outflows: ForecastCardContributorSide(
					rows: outflows, total: -203_000,
					rest: ForecastCardContributorRest(schedules: 2, occurrences: 3, amount: -2_500)
				),
				internalTransfers: 1, rowsShown: 5
			)
			return .balanceForecast(
				range: WidgetRange(start: november.firstDay, end: november.lastDay, mode: "sliding-window"), source: .schedules, granularity: .daily,
				zeroBased: false, hasForecast: true, points: points, low: low == points.last ? nil : low, scheduled: 3, filtered: !config.conditions.isEmpty, today: nil,
				fromToday: false, lines: [], contributors: contributors
			)
		case .ageOfMoney:
			let points = [33, 35, 36, 38, 38, 41].enumerated().map { AgePoint(period: months[$0.offset].firstDay, days: Int64($0.element)) }
			return .ageOfMoney(start: months[0].firstDay, end: november.lastDay, granularity: .monthly, points: points, currentDays: 41, trend: .up, insufficientData: false)
		case .monteCarlo:
			let chart = (0...20).map { year -> MonteCarloCardPoint in
				let middle = 9_500_000 + Double(year) * 2_400_000
				return MonteCarloCardPoint(
					year: UInt32(year), age: 45 + Double(year), p10: middle - Double(year) * 1_100_000, p25: middle - Double(year) * 550_000,
					p50: middle, p75: middle + Double(year) * 800_000, p90: middle + Double(year) * 1_600_000
				)
			}
			return .monteCarlo(successPercent: 85.3, startAge: 45, endAge: 90, simulations: 5_000, chart: chart)
		}
	}

	func add(page: String, kind: WidgetKind, frame: (Int64, Int64, Int64, Int64), config: WidgetConfig) throws -> String {
		try lock.withLock {
			guard let index = sheets.firstIndex(where: { $0.id == page }) else { throw FfiError.NotFound(entity: "dashboard", id: page) }
			next += 1
			let id = "added-\(next)"
			sheets[index].cards.append(card(id: id, kind: kind, frame: frame, config: config))
			return id
		}
	}

	func remove(_ id: String) throws {
		try update(id) { _ in nil }
	}

	func configure(_ id: String, _ config: WidgetConfig) throws {
		try update(id) { card in
			guard let kind = card.kind else { return card }
			return self.card(id: card.id, kind: kind, frame: (card.x, card.y, card.width, card.height), config: config)
		}
	}

	func place(_ id: String, x: Int64, y: Int64, width: Int64, height: Int64) throws {
		try update(id) { card in
			var card = card
			(card.x, card.y, card.width, card.height) = (x, y, width, height)
			return card
		}
	}

	func createDashboard(_ name: String) -> String {
		lock.withLock {
			next += 1
			let id = "page-\(next)"
			sheets.append(DashboardSheet(id: id, name: name, cards: []))
			return id
		}
	}

	func renameDashboard(_ id: String, _ name: String) {
		lock.withLock {
			if let index = sheets.firstIndex(where: { $0.id == id }) { sheets[index].name = name }
		}
	}

	func moveDashboard(_ id: String, before: String?) throws {
		try lock.withLock {
			guard let from = sheets.firstIndex(where: { $0.id == id }) else { throw FfiError.NotFound(entity: "dashboard", id: id) }
			if let before, !sheets.contains(where: { $0.id == before }) { throw FfiError.NotFound(entity: "dashboard", id: before) }
			guard before != id else { return }
			let moved = sheets.remove(at: from)
			let to = before.flatMap { before in sheets.firstIndex { $0.id == before } } ?? sheets.endIndex
			sheets.insert(moved, at: to)
		}
	}

	func deleteDashboard(_ id: String) {
		lock.withLock { sheets.removeAll { $0.id == id } }
	}

	private func update(_ id: String, _ change: (DashboardCard) -> DashboardCard?) throws {
		try lock.withLock {
			for page in sheets.indices {
				if let index = sheets[page].cards.firstIndex(where: { $0.id == id }) {
					if let changed = change(sheets[page].cards[index]) {
						sheets[page].cards[index] = changed
					} else {
						sheets[page].cards.remove(at: index)
					}
					return
				}
			}
			throw FfiError.NotFound(entity: "widget", id: id)
		}
	}
}
#endif
