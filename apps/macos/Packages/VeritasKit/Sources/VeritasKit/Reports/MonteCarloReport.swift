import Foundation
import VeritasCore

/// Actual 26.12's Monte Carlo report page beyond the fan chart
/// (`MonteCarlo.tsx`): the cashflow and pot balances of one run, the runs
/// list and the drill-in it opens, and the depletion histogram. The core
/// computes every figure; this holds what's on screen.
@MainActor
@Observable
public final class MonteCarloReportModel {
	public enum View: String, CaseIterable, Sendable {
		case chart, cashflow, pots, runs

		public var title: String {
			switch self {
			case .chart: "Chart"
			case .cashflow: "Cash flow"
			case .pots: "Pots"
			case .runs: "Runs"
			}
		}

		/// The section's heading, as Actual's page names it.
		public var heading: String {
			switch self {
			case .chart: "Portfolio performance"
			case .cashflow: "Cash flow"
			case .pots: "Pot balances"
			case .runs: "Simulation runs"
			}
		}
	}

	public enum Chart: String, CaseIterable, Sendable {
		case cashflow, pots

		public var title: String { self == .cashflow ? "Cash flow" : "Pots" }
	}

	public enum SortOrder: String, CaseIterable, Sendable {
		case worstFirst, bestFirst

		public var title: String { self == .worstFirst ? "Worst outcomes first" : "Best outcomes first" }
	}

	/// The runs list's page size (`MonteCarloRunsTable.tsx`).
	public static let pageSize = 20

	/// The main chart's views (`MonteCarloGraphView`), in Actual's picker order.
	public enum FanView: Hashable, Sendable {
		case all
		case line(MonteCarloFanView)

		public static let allCases: [FanView] = [.all, .line(.singleWorst), .line(.worstCase), .line(.pessimistic), .line(.median), .line(.optimistic)]

		public var title: String {
			switch self {
			case .all: "All scenarios"
			case .line(.singleWorst): "Single worst run"
			case .line(.worstCase): "Worst-case scenario (5th percentile)"
			case .line(.pessimistic): "Pessimistic scenario (30th percentile)"
			case .line(.median): "Median scenario (50th percentile)"
			case .line(.optimistic): "Optimistic scenario (70th percentile)"
			}
		}
	}

	public let widgetID: String
	public var view: View = .chart
	public var fanView: FanView = .all
	/// The run the cashflow and pots views chart: a percentile of the
	/// worst-first ranking, the median to start.
	public var scenarioPercentile = 0.5
	public private(set) var scenario: MonteCarloRun?
	public private(set) var report: MonteCarloReport?
	public var sortOrder: SortOrder = .worstFirst {
		didSet {
			page = 0
			highlightedRank = nil
		}
	}
	public var page = 0
	/// The row a "Jump to" landed on.
	public private(set) var highlightedRank: Int?
	/// The run opened from the list, and which chart sits above its table.
	public private(set) var selected: MonteCarloRun?
	public var detailChart: Chart = .cashflow

	@ObservationIgnored let workspace: WorkspaceModel

	public init(workspace: WorkspaceModel, widgetID: String) {
		self.workspace = workspace
		self.widgetID = widgetID
	}

	public var format: MoneyFormat { workspace.format }

	public private(set) var loadsInFlight = 0
	public var isLoading: Bool { loadsInFlight > 0 }

	public func load() async {
		loadsInFlight += 1
		defer { loadsInFlight -= 1 }
		let widgetID = widgetID
		let percentile = scenarioPercentile
		async let report = workspace.report { try await $0.monteCarloReport(widgetID) }
		async let scenario = workspace.report { try await $0.monteCarloRun(widgetID, percentile: percentile) }
		let (loadedReport, loadedScenario) = await (report, scenario)
		if let loadedReport { self.report = loadedReport }
		if let loadedScenario, percentile == scenarioPercentile { self.scenario = loadedScenario }
		if let index = selected?.simulationIndex { await open(index) }
	}

	public func loadScenario() async {
		let widgetID = widgetID
		let percentile = scenarioPercentile
		guard let loaded = await workspace.report({ try await $0.monteCarloRun(widgetID, percentile: percentile) }) else { return }
		if percentile == scenarioPercentile { scenario = loaded }
	}

	public func open(_ simulationIndex: UInt32) async {
		let widgetID = widgetID
		selected = await workspace.report { try await $0.monteCarloRunAt(widgetID, simulationIndex: simulationIndex) }
	}

	public func closeRun() {
		selected = nil
	}

	// MARK: The runs list

	public var pageCount: Int {
		max(1, ((report?.runs.count ?? 0) + Self.pageSize - 1) / Self.pageSize)
	}

	public var currentPage: Int { min(page, pageCount - 1) }

	/// The page's rows, each with its rank in the current order.
	public var pageRows: [(rank: Int, run: MonteCarloRunSummary)] {
		guard let runs = report?.runs else { return [] }
		let start = currentPage * Self.pageSize
		let end = min(runs.count, start + Self.pageSize)
		guard start < end else { return [] }
		return (start..<end).map { rank in
			(rank, runs[sortOrder == .bestFirst ? runs.count - 1 - rank : rank])
		}
	}

	/// `jumpToPercentile`: the page holding that percentile's run, with it
	/// highlighted.
	public func jump(to percentile: Double) {
		guard let count = report?.runs.count, count > 0 else { return }
		let worstFirst = Int(monteCarloRunRank(runCount: UInt32(count), percentile: percentile))
		let rank = sortOrder == .worstFirst ? worstFirst : count - 1 - worstFirst
		page = rank / Self.pageSize
		highlightedRank = rank
	}

	public func turnPage(by offset: Int) {
		page = min(max(0, currentPage + offset), pageCount - 1)
		highlightedRank = nil
	}
}

/// The words around the report page's charts, list and histogram, kept to
/// Actual's.
public enum MonteCarloReportWords {
	public static let cashflowCaption = "Each year of this run, with withdrawals and income above zero, and planned spending, tax, contributions, money saved into the surplus pot and any one-off withdrawals below it."
	public static let potsCaption = "What each pot was worth at the end of every year of this simulated run, stacked to the plan's total, with locked pots and the surplus pot included."
	public static let moneyIn = "Money in"
	public static let moneyOut = "Money out"
	public static let potsLegend = "Pots"
	public static let afterRanOut = "After the money ran out"

	/// The cash flow hover's line for a year after the money ran out, `nil` before it.
	public static func unfundedNote(_ point: MonteCarloCashflowPoint, series: [MonteCarloSeries]) -> String? {
		guard point.afterDepletion else { return nil }
		let withdrawsOnce = series.indices.contains { series[$0].kind == .lumpSum && point.amounts[$0] != 0 }
		return withdrawsOnce
			? "The money ran out in an earlier year, so nothing came out of the pots. Income could go only toward spending, not one-off withdrawals."
			: "The money ran out in an earlier year, so nothing came out of the pots, and only income could go toward spending."
	}

	/// The pots hover's line for a year after the money ran out, `nil` before it.
	public static func potsRanOutNote(_ point: MonteCarloPotBalancesPoint) -> String? {
		point.afterDepletion
			? "The money ran out in an earlier year, so this run stops following every pot, even a locked one that may still hold money."
			: nil
	}
	public static let total = "Total"

	/// A series' label (`buildMonteCarloCashflowChart`).
	public static func label(_ series: MonteCarloSeries, pots: [MonteCarloPotChoice]) -> String {
		let named = { (fallback: String) in series.name.isEmpty ? fallback : series.name }
		switch series.kind {
		case .pot: return Int(series.index) < pots.count ? CardWords.potLabel(pots, index: Int(series.index)) : named("Pot \(series.index + 1)")
		case .income: return named("Income \(series.index + 1)")
		case .phase: return named("Phase \(series.index + 1)")
		case .tax: return "Tax"
		case .contribution: return named("Contribution \(series.index + 1)")
		case .surplus: return "Saved into \(surplusLabel(pots))"
		case .lumpSum: return named("One-off \(series.index + 1)")
		}
	}

	/// `getMonteCarloSurplusPotLabel`.
	public static func surplusLabel(_ pots: [MonteCarloPotChoice]) -> String {
		pots.firstIndex { $0.isSurplus }.map { CardWords.potLabel(pots, index: $0) } ?? "Surplus cash"
	}

	public static func heading(_ group: MonteCarloCashflowGroupKind) -> String {
		switch group {
		case .withdrawals: "Withdrawals"
		case .income: "Income"
		case .tax: "Tax"
		case .spending: "Spending"
		case .contributions: "Contributions"
		case .saved: "Saved"
		case .lumpSums: "One-off withdrawals"
		}
	}

	public static func age(_ age: Double) -> String { "Age \(CardWords.number(age))" }

	public static func unspentIncome(_ amount: String) -> String {
		"Unspent income: \(amount). It leaves the plan."
	}

	private static func count(_ number: Int) -> String { number.formatted(.number.grouping(.automatic)) }

	// MARK: The runs list

	public static func showing(from: Int, to: Int, total: Int) -> String {
		"Runs \(count(from)) to \(count(to)) of \(count(total))"
	}

	public static func outcome(_ run: MonteCarloRunSummary) -> String {
		run.depletionAge.map { "Ran out at age \(CardWords.number($0))" } ?? "Survived"
	}

	public static let jumpTo = "Jump to…"

	// MARK: The main chart

	/// The sentence over a single-line view (`MonteCarlo.tsx:556-571`).
	public static func lineCaption(_ view: MonteCarloFanView, simulationCount: UInt32) -> String {
		switch view {
		case .singleWorst: "Of all \(count(Int(simulationCount))) runs, the one where the money ran out earliest."
		case .worstCase: "95% of runs stayed above this line."
		case .pessimistic: "70% of runs stayed above this line."
		case .median: "Half of the runs stayed above this line."
		case .optimistic: "30% of runs stayed above this line."
		}
	}

	/// The tooltip's line label (`MonteCarloGraphTooltip.tsx`).
	public static func lineLabel(_ view: MonteCarloFanView) -> String {
		switch view {
		case .singleWorst: "Single worst run:"
		case .worstCase: "Worst-case (5th percentile):"
		case .pessimistic: "Pessimistic (30th percentile):"
		case .median: "Median (50th percentile):"
		case .optimistic: "Optimistic (70th percentile):"
		}
	}

	/// The tooltip's rows for "All scenarios", best first.
	public static let bandLabels = ["Best 10%:", "Top quartile:", "Median:", "Bottom quartile:", "Worst 10%:"]

	public static func fanTooltipTitle(_ point: MonteCarloFanPoint) -> String {
		point.year == 0 ? "Start (age \(CardWords.number(point.age)))" : "Age \(CardWords.number(point.age))"
	}

	// MARK: How the simulation works

	public static let howItWorksTitle = "How does this simulation work?"

	public static let howItWorks = "Each scenario replays your retirement with a different sequence of yearly investment returns. At the start of every year, any income arrives and any contributions are paid in, some of them out of that income. The income pays for the year's spending first and the withdrawal covers the rest. Anything left unspent goes into the Surplus cash pot for later years when the plan keeps one, and otherwise leaves the plan. Then each pot grows or shrinks with that year's return. Pots with an access age stay invested but can't fund withdrawals until you reach it. If the accessible pots can't cover what a year's spending still needs, the plan counts as having run out, even if locked pots still hold money. The shaded bands show the range of outcomes across all scenarios: the darker band covers the middle half, and the lighter band covers 80% of them."

	/// The paragraph for the plan's return model (`MonteCarlo.tsx:786-826`).
	public static func returnModelNote(_ report: MonteCarloReport) -> String {
		let years = "\(report.historyFirstYear)–\(report.historyLastYear)"
		switch report.returnModel {
		case .normal:
			return "This is a simplified model. Each year's return is drawn on its own from a normal distribution, so it misses how bad years tend to bunch together and how often extreme years come, and fees and taxes are only as accurate as the rates you enter."
		case .historicalBootstrap:
			return "Returns are actual US market years (\(years), S&P 500 / 10-year Treasuries / T-bills, Damodaran data) drawn in random order for each pot's allocation mix. Each sampled year brings its own actual US inflation with it, so high-inflation markets stay high-inflation. Real crash years are included, but multi-year momentum is lost by shuffling, fees and taxes are only as accurate as the rates you enter, and US history has been unusually good, so results may be optimistic for globally diversified portfolios."
		case .historicalBlockBootstrap:
			return "Each scenario chains together blocks of consecutive actual US market years (\(years), S&P 500 / 10-year Treasuries / T-bills, Damodaran data): each year usually carries on to the next real year, and now and then jumps to a different point in history, wrapping around the end of the data. Each year brings its own actual US inflation with it. Crashes keep the years that followed them within a block, but patterns are broken where blocks join, fees and taxes are only as accurate as the rates you enter, and US history may be optimistic for globally diversified portfolios."
		case .historicalSequence:
			return "Each scenario replays actual US market history (\(years), S&P 500 / 10-year Treasuries / T-bills, Damodaran data) starting from a different year, wrapping around the end of the data. Each replayed year brings its own actual US inflation with it. This preserves real crashes and recoveries, but there are only as many scenarios as start years, fees and taxes are only as accurate as the rates you enter, and US history may be optimistic for globally diversified portfolios."
		}
	}
	public static let backToRuns = "Back to all runs"

	// MARK: The histogram

	public static let histogramTitle = "When did the money run out?"
	public static let everyRunLasted = "The money lasted the whole plan in every run."

	public static func histogramCaption(_ report: MonteCarloReport) -> String {
		"This shows the \(count(Int(report.failedCount))) of \(count(Int(report.simulationCount))) runs where the money ran out. In the other \(count(Int(report.survivedCount))), it lasted the whole plan."
	}

	/// Actual falls back to the first year's age when there is no failure.
	public static func histogramSummary(_ report: MonteCarloReport) -> String {
		let fallback = report.startAge
		let age = { (value: Double?) in CardWords.number(value ?? fallback) }
		return "At worst, the money ran out at age \(age(report.earliestDepletionAge)). In the runs where it ran out, that was typically at \(age(report.medianDepletionAge)), and the latest was at \(age(report.latestDepletionAge))."
	}

	public static func bar(_ bin: MonteCarloDepletionBin, total: UInt32) -> String {
		"Money ran out at age \(CardWords.number(bin.age)) in \(count(Int(bin.count))) of \(count(Int(total))) runs"
	}
}

extension MonteCarloSeries {
	/// Planned spending or a one-off withdrawal: the bars a year after the money ran out leaves unfunded.
	public var isSpending: Bool { kind == .phase || kind == .lumpSum }
}

extension MonteCarloCashflow {
	/// The first spending bar drawn in a year after the money ran out, by its place in money in and
	/// then money out, or `nil` when the run never ran out or spent nothing after it did.
	public var firstUnfunded: Int? {
		let series = inflow + outflow
		return series.indices.first { index in
			series[index].isSpending && points.contains { $0.afterDepletion && $0.amounts[index] != 0 }
		}
	}
}
