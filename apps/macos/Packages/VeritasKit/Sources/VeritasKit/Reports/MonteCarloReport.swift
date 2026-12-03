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
		case cashflow, pots, runs

		public var title: String {
			switch self {
			case .cashflow: "Cashflow"
			case .pots: "Pots"
			case .runs: "Runs"
			}
		}

		/// The section's heading, as Actual's page names it.
		public var heading: String {
			switch self {
			case .cashflow: "Cashflow"
			case .pots: "Pot balances"
			case .runs: "Simulation runs"
			}
		}
	}

	public enum Chart: String, CaseIterable, Sendable {
		case cashflow, pots

		public var title: String { self == .cashflow ? "Cashflow" : "Pots" }
	}

	public enum SortOrder: String, CaseIterable, Sendable {
		case worstFirst, bestFirst

		public var title: String { self == .worstFirst ? "Worst outcomes first" : "Best outcomes first" }
	}

	/// The runs list's page size (`MonteCarloRunsTable.tsx`).
	public static let pageSize = 20

	public let widgetID: String
	public var view: View = .cashflow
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

	public func load() async {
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
		let worstFirst = Int((percentile * Double(count - 1)).rounded())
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
	public static let cashflowCaption = "Money flowing in and out each year of this simulated run: withdrawals and income above zero; planned spending, tax, contributions, money saved into the surplus pot and any one-off withdrawals below."
	public static let potsCaption = "What each pot was worth at the end of every year of this simulated run, stacked to the plan's total - locked pots and the surplus pot included."
	public static let moneyIn = "Money in"
	public static let moneyOut = "Money out"
	public static let potsLegend = "Pots"
	public static let unfundedNote = "The pots had already run out - this spending went unfunded."
	public static let potsRanOutNote = "The pots had run out by this year."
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
		"Unspent income: \(amount) - it leaves the plan."
	}

	// MARK: The runs list

	public static func showing(from: Int, to: Int, total: Int) -> String {
		"Showing \(from)-\(to) of \(total) runs"
	}

	public static func outcome(_ run: MonteCarloRunSummary) -> String {
		run.depletionAge.map { "Ran out at age \(CardWords.number($0))" } ?? "Survived"
	}

	public static let jumpTo = "Jump to…"
	public static let backToRuns = "Back to all runs"

	// MARK: The histogram

	public static let histogramTitle = "When did the pot run out?"
	public static let everyRunLasted = "The pot survived the full time horizon in every simulated scenario."

	public static func histogramCaption(_ report: MonteCarloReport) -> String {
		"Only the \(report.failedCount) of \(report.simulationCount) scenarios that ran out of money are shown here - the other \(report.survivedCount) kept a positive balance for the full horizon."
	}

	/// Actual falls back to the first year's age when there is no failure.
	public static func histogramSummary(_ report: MonteCarloReport) -> String {
		let fallback = report.startAge
		let age = { (value: Double?) in CardWords.number(value ?? fallback) }
		return "Worst case: money ran out at age \(age(report.earliestDepletionAge)). Among failures, the typical depletion age was \(age(report.medianDepletionAge)); the luckiest failure lasted until age \(age(report.latestDepletionAge))."
	}

	public static func bar(_ bin: MonteCarloDepletionBin, total: UInt32) -> String {
		"\(bin.count) of \(total) scenarios ran out of money at age \(CardWords.number(bin.age))"
	}
}
