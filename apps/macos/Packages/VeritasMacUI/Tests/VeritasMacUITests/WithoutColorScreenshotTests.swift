import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// The report charts with Differentiate Without Color off and on, into target/screenshots/reports.
@MainActor
@Suite(.processGlobals)
struct WithoutColorScreenshotTests {
	private let shots = ReportScreenshotTests()

	private func workspace() async -> WorkspaceModel {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		return workspace
	}

	private func both(_ view: some View, named name: String, size: CGSize) throws {
		for on in [false, true] {
			try shots.render(view.environment(\.withoutColorOverride, on), named: "\(name)-without-color-\(on ? "on" : "off")", size: size)
		}
	}

	/// The stub plan with smaller pots, so it runs out at 79 and the years after are short.
	@Test func monteCarloCashflowThatRunsOut() throws {
		let chart = CashflowChart(run: try StubDashboards.run("montecarlo", percentile: 0.5, runsOut: true), format: MoneyFormat(currencySymbol: "$"))
			.frame(width: 760, height: 360)
			.padding(Spacing.s4)
		try both(chart, named: "monte-carlo-cashflow-runs-out", size: CGSize(width: 792, height: 392))
	}

	@Test func dashboard() async throws {
		let workspace = await workspace()
		let model = DashboardModel(workspace: workspace)
		await model.load()
		for (index, page) in model.sheets.enumerated() {
			model.pageID = page.id
			try both(DashboardScreen(workspace: workspace, model: model), named: "dashboard-\(index)", size: CGSize(width: 1440, height: 1800))
		}
	}

	@Test func netProfit() async throws {
		let workspace = await workspace()
		let model = NetProfitModel(workspace: workspace, thisMonth: ReportScreenshotTests.november)
		await model.load()
		try both(NetProfitScreen(workspace: workspace, model: model), named: "net-profit", size: CGSize(width: 1100, height: 760))
	}

	@Test func standardReports() async throws {
		let workspace = await workspace()
		for kind in [StandardReport.netWorth, .incomeVsExpense] {
			let model = CustomReportsModel(workspace: workspace, thisMonth: ReportScreenshotTests.november)
			await model.load()
			await model.show(.standard(kind))
			try both(CustomReportPane(model: model) { _ in }, named: "standard-\(kind.rawValue)", size: CGSize(width: 1200, height: 820))
		}
	}

	@Test func stackedCustomReport() async throws {
		let workspace = await workspace()
		let model = CustomReportsModel(workspace: workspace, thisMonth: ReportScreenshotTests.november)
		await model.load()
		await model.show(.custom(id: "spending"))
		await model.edit()
		model.draft?.settings.totalMode = false
		model.draft?.settings.graphType = "StackedBarGraph"
		await model.refreshPreview()
		try both(ReportEditor(model: model), named: "custom-report-stacked", size: CGSize(width: Size.dialogLarge, height: Size.dialogLargeHeight))
	}

	/// The stub budget has no overspending, so this card is given some, here only, to picture the hatch.
	@Test func overspendingOnBudgetAnalysis() async throws {
		let workspace = await workspace()
		let model = DashboardModel(workspace: workspace)
		await model.load()
		var found: DashboardCard?
		for page in model.sheets where found == nil {
			model.pageID = page.id
			found = model.sheet?.cards.first { $0.kind == .budgetAnalysis }
		}
		let card = try #require(found)
		guard case .budgetAnalysis(let start, let end, var months, let budgeted, let spent, _, _) = card.content else {
			Issue.record("the stub's Budget analysis card")
			return
		}
		for index in months.indices where index % 2 == 1 {
			months[index].overspendingAdjustment = 18_500
		}
		let overspent = DashboardCard(
			id: card.id, kind: card.kind, rawKind: card.rawKind, x: 0, y: 0, width: 6, height: 3, config: card.config,
			content: .budgetAnalysis(start: start, end: end, months: months, totalBudgeted: budgeted, totalSpent: spent, totalOverspendingAdjustment: 55_500, finalOverspendingAdjustment: 18_500)
		)
		let size: (width: Int64, height: Int64) = (6, 3)
		let frame = CardPreview.frame(size)
		try both(
			CardPreview(card: overspent, format: workspace.format, size: size).frame(width: frame.width, height: frame.height).padding(Spacing.s5),
			named: "budget-analysis-overspent",
			size: CGSize(width: frame.width + 2 * Spacing.s5, height: frame.height + 2 * Spacing.s5)
		)
	}
}
