import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// Charts' month, day and year axes on cards and report pages, light and dark, into
/// target/screenshots/reports/month-axis-*.
@MainActor
@Suite(.serialized, .processGlobals)
struct MonthAxisScreenshotTests {
	private let shots = ReportScreenshotTests()

	private func card(_ keys: [String], unit: ReportIntervalUnit, columns: Int64, named name: String) throws {
		let card = DashboardCard(
			id: "axis", kind: .customReport, rawKind: "custom-report", x: 0, y: 0, width: columns, height: 2, config: .empty,
			content: .customReport(report: MonthAxisTests.report(keys, unit: unit))
		)
		let page = CustomReportCardRoomTests.Page.usual
		let size = CGSize(width: CGFloat(columns) * page.column + CGFloat(columns - 1) * DashboardGrid.gap, height: DashboardGrid.height(2))
		try shots.render(
			DashboardCardFace(card: card, format: MoneyFormat(currencySymbol: "$")).frame(width: size.width, height: size.height).padding(Spacing.s4),
			named: "month-axis-\(name)", size: CGSize(width: size.width + 2 * Spacing.s4, height: size.height + 2 * Spacing.s4)
		)
	}

	/// A custom report's expanded chart, sized so its plot is `plot` points wide.
	private func chart(_ keys: [String], unit: ReportIntervalUnit, plot: CGFloat, named name: String) async throws {
		let view = MonthAxisTests.report(keys, unit: unit)
		let chart = CustomReportChart(data: try #require(view.data), settings: view.settings, format: MoneyFormat(currencySymbol: "$"), expanded: true)
		let probe = CGSize(width: plot + 120, height: 300)
		let first = try #require(try await MonthAxisTests.draw(chart, size: probe, until: "customReport.plot").all["customReport.plot"])
		let size = CGSize(width: probe.width - (first.width - plot), height: 300)
		let drawn = try #require(try await MonthAxisTests.draw(chart, size: size, until: "customReport.plot").all["customReport.plot"])
		try #require(abs(drawn.width - plot) < 0.5, "\(name): the plot is \(drawn.width) pt, not \(plot)")
		try shots.render(
			chart.frame(width: size.width, height: size.height).padding(Spacing.s4),
			named: "month-axis-\(name)", size: CGSize(width: size.width + 2 * Spacing.s4, height: size.height + 2 * Spacing.s4)
		)
	}

	@Test func cards() throws {
		let months = { (count: Int) in MonthAxisTests.monthKeys(MonthAxisTests.months(from: Month(year: 2026, month: 12).adding(months: -count), count: count)) }
		try card(months(12), unit: .monthly, columns: 2, named: "card-12-months-2-columns")
		try card(months(24), unit: .monthly, columns: 3, named: "card-24-months-3-columns")
		try card(MonthAxisTests.dayKeys(from: "2025-12-10", count: 31, every: 1), unit: .daily, columns: 2, named: "card-31-days-2-columns")
		try card(MonthAxisTests.dayKeys(from: "2025-12-10", count: 60, every: 1), unit: .daily, columns: 3, named: "card-60-days-3-columns")
		try card(MonthAxisTests.yearKeys(from: 2015, count: 12), unit: .yearly, columns: 2, named: "card-12-years-2-columns")
	}

	@Test func plotWidthsTheReviewerAskedFor() async throws {
		let days = { (first: String, count: Int) in MonthAxisTests.dayKeys(from: first, count: count, every: 1) }
		try await chart(days("2025-12-10", 31), unit: .daily, plot: 440, named: "31-days-plot-440")
		try await chart(days("2025-12-10", 31), unit: .daily, plot: 442, named: "31-days-plot-442")
		try await chart(days("2025-12-25", 14), unit: .daily, plot: 867, named: "14-days-plot-867")
		try await chart(days("2025-12-25", 14), unit: .daily, plot: 869, named: "14-days-plot-869")
		try await chart(days("2025-12-10", 60), unit: .daily, plot: 203, named: "60-days-plot-203")
	}
}
