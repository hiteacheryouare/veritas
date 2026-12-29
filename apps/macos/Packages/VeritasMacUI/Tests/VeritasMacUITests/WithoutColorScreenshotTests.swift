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
}
