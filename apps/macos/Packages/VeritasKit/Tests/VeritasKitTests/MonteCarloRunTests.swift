import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// The Monte Carlo run detail's words, kept to Actual's
/// (`MonteCarloRunDetailTable.tsx`, `monteCarloYearStory.ts`).
struct MonteCarloRunTests {
	static let rule = MonteCarloRuleSettings(
		prosperityTriggerPct: 0.2, prosperityIncreasePct: 0.1, preservationTriggerPct: 0.2, preservationCutPct: 0.1,
		balanceThresholdMultiple: 1.5, consecutiveYears: 3, ratchetIncreasePct: 0.05, floorPct: 0.15, ceilingPct: 0.2,
		upperRateThreshold: 0.06, upperCutPct: 0.1, lowerRateThreshold: 0.04, lowerIncreasePct: 0.05
	)

	static func year(
		_ number: UInt32, start: Double, withdrawal: Double = 2_000_000, planned: Double = 2_000_000, spent: Double = 2_000_000,
		growth: Double = 0, end: Double, lumpSum: Double = 0, lumpSumTax: Double = 0, asked: [Double] = [0, 0],
		locked: Double? = nil, after: Bool = false, explanation: MonteCarloRuleExplanation? = nil,
		failure: Bool = false, funding: MonteCarloFunding = .fromPots(spent: 2_000_000), outcome: MonteCarloLumpSumOutcome? = nil,
		versusPlan: MonteCarloSpentVersusPlan = .asPlanned
	) -> MonteCarloYear {
		MonteCarloYear(
			year: number, startBalance: start, withdrawal: withdrawal, plannedSpending: planned, spent: spent, growth: growth,
			endBalance: end, potBalances: [end], potStartBalances: [start], inflation: nil, income: 0, incomeAmounts: [],
			incomeTax: 0, unspentIncome: 0, surplusSaved: 0, contributions: 0, potContributions: [0], contributionAmounts: [],
			potWithdrawals: [withdrawal], potTaxes: [0], potTaxables: [0], taxPaid: 0, lumpSumWithdrawal: lumpSum,
			lumpSumTax: lumpSumTax, lumpSumAmounts: asked, potLumpSums: [lumpSum], feesPaid: 0, potFees: [0],
			potReturns: [0], ruleExplanation: explanation, minimumApplied: false, inaccessibleBalance: locked,
			afterDepletion: after, allocations: [], isFailure: failure, growthRate: failure ? nil : 0, funding: funding,
			lumpSumOutcome: outcome, spentVersusPlan: versusPlan, netIncome: 0, netWithdrawal: withdrawal,
			contributed: 0, potContributed: [0]
		)
	}

	/// PAR-4's P4-4: a pot of 120,000.00, 20,000.00 a year, and a
	/// 100,000.00 house deposit at 62 that the pot can't fund.
	static let failed = MonteCarloRun(
		simulationIndex: 41, simulationCount: 1_000, startAge: 60,
		years: [
			year(1, start: 12_000_000, end: 10_000_000),
			year(2, start: 10_000_000, end: 8_000_000),
			year(
				3, start: 8_000_000, withdrawal: 0, spent: 0, end: 0, lumpSum: 8_000_000, asked: [10_000_000, 0], failure: true,
				funding: .short(spent: 0, planned: 2_000_000, locked: nil),
				outcome: MonteCarloLumpSumOutcome(requested: 10_000_000, received: 8_000_000, short: true),
				versusPlan: .short(by: 2_000_000)
			),
			year(4, start: 0, withdrawal: 0, spent: 0, end: 0, after: true)
		],
		pots: [MonteCarloPotChoice(id: "only", name: "", isSurplus: false, accessAge: nil)],
		lumpSumNames: ["House deposit", ""], incomeStreamNames: [], hasContributions: false, rule: rule, survived: false,
		totals: MonteCarloRunTotals(withdrawn: 12_000_000, tax: 0, fees: 0, income: 0, incomeTax: 0, lumpSums: 8_000_000),
		cashflow: MonteCarloCashflow(inflow: [], outflow: [], groups: [], points: []), potBalances: []
	)

	let format = MoneyFormat()

	@Test func theTableStopsAtTheFailureAndSaysWhenTheRunRanOut() {
		let words = MonteCarloRunWords(run: Self.failed, format: format)
		#expect(words.years.map(\.year) == [1, 2, 3], "after-depletion years stay out of the table")
		#expect(words.header == "Run 42 of 1000 ran out at age 62")
		#expect(words.isFailure(words.years[2]) && words.growthPercent(words.years[2]) == nil)
		#expect(words.hasLumpSums && !words.hasIncome && !words.showsInflation && !words.showsAllocation)
		#expect(words.totals == "Total withdrawn over this run: 120,000.00. 80,000.00 of that was one-off withdrawals.")
	}

	@Test func aLumpSumThePotsCannotFundIsToldAsShort() {
		let words = MonteCarloRunWords(run: Self.failed, format: format)
		let year = words.years[2]
		#expect(words.story(year) == [
			"Only 0.00 of the 20,000.00 planned could be funded, because the plan ran out of accessible money here.",
			"The 100,000.00 one-off withdrawal \"House deposit\" could not be fully funded."
		])
		#expect(words.working(year).contains("One-off withdrawals: 100,000.00 requested, but only 80,000.00 could be taken. (House deposit: 100,000.00)"))
	}

	@Test func aFundedTaxedLumpSumReadsAsTakenWithItsGrossAndTax() {
		var run = Self.failed
		run.years = [Self.year(
			3, start: 36_000_000, end: 24_000_000, lumpSum: 10_000_000, lumpSumTax: 2_500_000, asked: [0, 7_500_000],
			outcome: MonteCarloLumpSumOutcome(requested: 7_500_000, received: 7_500_000, short: false)
		)]
		run.survived = true
		let words = MonteCarloRunWords(run: run, format: format)
		let year = words.years[0]
		#expect(words.header == "Run 42 of 1000 survived to age 63")
		#expect(words.story(year) == [
			"Spent 20,000.00 as planned, funded from the pots.",
			"A one-off withdrawal of 75,000.00 was taken from the pots."
		])
		#expect(words.working(year) == [
			"Withdrawal: 20,000.00, untaxed.",
			"One-off withdrawals: 100,000.00 gross − 25,000.00 tax = 75,000.00 received. (One-off 2: 75,000.00)",
			"Spent: 20,000.00, as planned."
		])
	}

	@Test func ruleWorkingQuotesTheConfiguredRule() {
		let words = MonteCarloRunWords(run: Self.failed, format: format)
		let cut = MonteCarloRuleExplanation.factor(
			rule: .guardrails, factor: 0.9, previousFactor: 1, planned: 2_000_000, adjusted: 1_800_000, action: .cut,
			currentRate: 0.0625, referenceRate: 0.05, ratchetStreak: nil, from: 2_000_000, versusPlan: nil
		)
		#expect(words.ruleWorking(cut) == "Guardrails: the withdrawal rate (6.25%) rose more than 20% above the planned rate (5%), so withdrawals were cut by 10%: 18,000.00 instead of the planned 20,000.00.")
		let year = Self.year(5, start: 30_000_000, withdrawal: 1_800_000, planned: 1_800_000, spent: 1_800_000, end: 28_200_000, explanation: cut)
		#expect(words.story(year).first == "Guardrails cut this year's spending from 20,000.00 to 18,000.00 because the withdrawal rate had climbed too far above the plan.")
		let streak = MonteCarloRuleExplanation.factor(
			rule: .ratcheting, factor: 1, previousFactor: 1, planned: 2_000_000, adjusted: 2_000_000, action: .none,
			currentRate: nil, referenceRate: nil, ratchetStreak: 2, from: 2_000_000, versusPlan: nil
		)
		#expect(words.ruleWorking(streak) == "Ratcheting: balance above 1.5× its starting level for 2 of 3 years, so there's no raise yet, taking the planned 20,000.00.")
		#expect(words.ruleWorking(.anchor(rate: 0.04)) == "Floor & ceiling: the first spending year takes the planned amount and sets the rule's rate at 4% of the accessible balance; future years stay within 15% below and 20% above the planned amount.")
	}

	@Test func spentShortOfThePlanIsTheCoresCall() {
		#expect(Self.failed.years[2].isShortOfPlan)
		#expect(!Self.failed.years[0].isShortOfPlan)
	}

	@Test func numbersReadAsActualPrintsThem() {
		#expect(MonteCarloRunWords.ruleRate(0.042_512_34) == "4.2512%")
		#expect(MonteCarloRunWords.percent(0.0525) == "5.25%")
		#expect(MonteCarloRunWords.allocation(MonteCarloAllocation(weights: MonteCarloWeights(stocks: 0.72, bonds: 0.28, cash: 0), mean: 0.05)) == "72% stocks, 28% bonds")
		#expect(MonteCarloRunWords.allocation(MonteCarloAllocation(weights: nil, mean: 0.06)) == "Custom, 6.0% return")
		#expect(MonteCarloRunWords.percentiles.map(\.title) == ["Worst run", "25th percentile", "Median run", "75th percentile", "Best run"])
	}

	@Test func theMonteCarloSettingsHaveNoRangeOrFilters() {
		#expect(!WidgetKind.monteCarlo.hasTimeFrame && !WidgetKind.monteCarlo.hasFilters, "Actual's card has neither")
	}

	@Test func theReportPagesWordsAreActuals() {
		let pots = [
			MonteCarloPotChoice(id: "spare", name: "", isSurplus: true, accessAge: nil),
			MonteCarloPotChoice(id: "isa", name: "ISA", isSurplus: false, accessAge: nil),
			MonteCarloPotChoice(id: "other", name: "", isSurplus: false, accessAge: nil)
		]
		let label = { (kind: MonteCarloSeriesKind, index: UInt32, name: String) in
			MonteCarloReportWords.label(MonteCarloSeries(kind: kind, index: index, name: name, color: .negative), pots: pots)
		}
		#expect(label(.pot, 2, "") == "Pot 2")
		#expect(label(.income, 1, "") == "Income 2")
		#expect(label(.phase, 0, "Go-go") == "Go-go")
		#expect(label(.tax, 0, "") == "Tax")
		#expect(label(.surplus, 0, "") == "Saved into Surplus cash")
		#expect(label(.lumpSum, 0, "") == "One-off 1")
		#expect(MonteCarloReportWords.heading(.lumpSums) == "One-off withdrawals")
		#expect(MonteCarloReportWords.outcome(MonteCarloRunSummary(simulationIndex: 0, depletionAge: 82, endingBalance: 0, totalWithdrawn: 0)) == "Ran out at age 82")
		#expect(MonteCarloReportWords.outcome(MonteCarloRunSummary(simulationIndex: 0, depletionAge: nil, endingBalance: 5, totalWithdrawn: 0)) == "Survived")
		let report = MonteCarloReport(
			simulationCount: 1_000, startAge: 60, runs: [], histogram: [MonteCarloDepletionBin(age: 82, count: 3)], failedCount: 3,
			survivedCount: 997, earliestDepletionAge: 82, medianDepletionAge: 82, latestDepletionAge: 82,
			fan: [MonteCarloFanPoint(year: 0, age: 60, p10: 1, p25: 2, p50: 3, p75: 4, p90: 5)], fanLines: [],
			returnModel: .historicalSequence, historyFirstYear: 1928, historyLastYear: 2025
		)
		#expect(MonteCarloReportWords.histogramCaption(report) == "Only the 3 of 1000 scenarios that ran out of money are shown here, and the other 997 kept a positive balance for the full horizon.")
		#expect(MonteCarloReportWords.histogramSummary(report) == "Worst case: money ran out at age 82. Among failures, the typical depletion age was 82; the luckiest failure lasted until age 82.")
		#expect(MonteCarloReportWords.bar(report.histogram[0], total: 1_000) == "3 of 1000 scenarios ran out of money at age 82")
		#expect(MonteCarloReportWords.fanTooltipTitle(report.fan[0]) == "Start (age 60)")
		#expect(MonteCarloReportWords.lineCaption(.singleWorst, simulationCount: 1_000) == "The unluckiest of all 1000 simulated runs, the one that ran out of money earliest.")
		#expect(MonteCarloReportWords.lineLabel(.pessimistic) == "Pessimistic (30th percentile):")
		#expect(MonteCarloReportModel.FanView.allCases.map(\.title) == ["All scenarios", "Single worst run", "Worst-case scenario (5th percentile)", "Pessimistic scenario (30th percentile)", "Median scenario (50th percentile)", "Optimistic scenario (70th percentile)"])
		#expect(MonteCarloReportWords.returnModelNote(report).hasPrefix("Each scenario replays actual US market history (1928–2025, S&P 500"))
	}

	@MainActor @Test func theRunsListPagesJumpsAndOpensRunsThroughTheCore() async throws {
		try await RealBudget.with { budget in
			let dashboard = DashboardModel(workspace: budget.workspace)
			await dashboard.load()
			await dashboard.add(.monteCarlo)
			let card = try #require(dashboard.sheet?.cards.last { $0.kind == .monteCarlo })
			let model = MonteCarloReportModel(workspace: budget.workspace, widgetID: card.id)
			await model.load()
			let report = try #require(model.report)
			#expect(report.runs.count == Int(report.simulationCount))
			#expect(report.failedCount + report.survivedCount == report.simulationCount)
			#expect(model.pageRows.count == MonteCarloReportModel.pageSize)
			#expect(model.pageRows.first?.run.simulationIndex == report.runs[0].simulationIndex, "worst first")
			model.jump(to: 0.5)
			let median = Int((0.5 * Double(report.runs.count - 1)).rounded())
			#expect(model.currentPage == median / MonteCarloReportModel.pageSize && model.highlightedRank == median)
			model.sortOrder = .bestFirst
			#expect(model.currentPage == 0 && model.highlightedRank == nil)
			#expect(model.pageRows.first?.run.simulationIndex == report.runs.last?.simulationIndex, "best first")
			#expect(model.view == .chart && model.fanView == .all)
			#expect(report.fan.count == report.fanLines.first?.values.count, "every line has a value per point")
			#expect(report.fanLines.map(\.view) == [.singleWorst, .worstCase, .pessimistic, .median, .optimistic])
			#expect(report.historyFirstYear < report.historyLastYear)
			let scenario = try #require(model.scenario)
			#expect(scenario.cashflow.points.count == scenario.years.count)
			#expect(scenario.potBalances.count == scenario.years.count)
			await model.open(report.runs[0].simulationIndex)
			#expect(model.selected?.simulationIndex == report.runs[0].simulationIndex)
			model.closeRun()
			#expect(model.selected == nil)
		}
	}

	@MainActor @Test func aSavedPlanOpensYearByYearThroughTheCore() async throws {
		try await RealBudget.with { budget in
			let model = DashboardModel(workspace: budget.workspace)
			await model.load()
			var config = WidgetConfig.empty
			config.monteCarlo = MonteCarloSettings(
				lumpSums: [MonteCarloLumpSum(id: "house", name: "House", age: 62, amount: 15_000_000, adjustsWithInflation: false, sourcePotId: nil, taxRate: 0, taxableFraction: 0)],
				pots: [], usesTaxBands: false, currentAge: 60, targetAge: 90, lastAge: 89,
				newLumpSum: MonteCarloLumpSum(id: "", name: "", age: 65, amount: 1_000_000, adjustsWithInflation: true, sourcePotId: nil, taxRate: 0, taxableFraction: 0)
			)
			await model.add(.monteCarlo, config: config)
			let card = try #require(model.sheet?.cards.first { $0.kind == .monteCarlo && $0.config.monteCarlo?.lumpSums.count == 1 })
			let run = MonteCarloRunModel(workspace: budget.workspace, widgetID: card.id)
			await run.load()
			let words = try #require(run.words)
			#expect(words.hasLumpSums && words.run.lumpSumNames == ["House"])
			#expect(words.years.contains { $0.lumpSumWithdrawal > 0 }, "the house deposit shows in the median run")
			let median = words.run.simulationIndex
			run.percentile = 0
			await run.load()
			#expect(run.run?.simulationIndex != median, "the worst run is another run")
		}
	}
}
