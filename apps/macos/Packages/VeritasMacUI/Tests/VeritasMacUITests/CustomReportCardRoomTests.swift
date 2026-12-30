import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// Custom report cards at the sizes a dashboard gives them, on the usual page and on the narrowest
/// that keeps 12 columns, with Differentiate Without Color on and off. The expected sizes are the
/// designer's table for ten groups.
@MainActor
@Suite(.processGlobals)
struct CustomReportCardRoomTests {
	enum Page: String, CaseIterable, Sendable {
		case usual, narrowest

		/// The grid's width: the usual 1028 pt page less its margins, or the narrowest 12-column grid.
		var grid: CGFloat { self == .usual ? 978 : DashboardGrid.narrowest }
		var column: CGFloat { (grid - DashboardGrid.gap * 11) / 12 }
	}

	enum Graph: String, CaseIterable, Sendable {
		case donut = "DonutGraph", line = "LineGraph", stack = "StackedBarGraph"
	}

	struct Expected {
		let chart: CGFloat
		var names = 0
		var legend = false
	}

	static let names = ["Rent", "Groceries", "Dining out", "Gas", "Household", "Phone", "Internet", "Hobbies", "Gifts", "Subscriptions"]
	static let sizes: [Int64] = [600_000, 150_000, 120_000, 90_000, 4_000, 3_000, 2_000, 1_500, 1_000, 500]

	/// What the designer's table says each size shows with the setting on.
	static func expected(_ graph: Graph, columns: Int64, rows: Int64, page: Page) -> Expected {
		let usual = page == .usual
		if rows == 1 { return Expected(chart: 44) }
		switch (graph, columns, rows) {
		case (.donut, 2, _): return Expected(chart: usual ? 121 : 102)
		case (.donut, 3, 2): return Expected(chart: 156)
		case (.donut, 3, 3): return usual ? Expected(chart: 158, legend: true) : Expected(chart: 175)
		case (.donut, 4, 2): return Expected(chart: usual ? 140 : 122, names: 4)
		case (.donut, 4, 3): return Expected(chart: usual ? 142 : 122, names: 4, legend: true)
		case (.donut, 6, 2): return Expected(chart: 140, names: 4)
		case (.donut, 6, 3): return Expected(chart: usual ? 186 : 164, names: 4, legend: true)
		case (_, 2, 2), (_, 3, 2), (_, 4, 2): return Expected(chart: 156)
		case (_, 2, 3): return Expected(chart: 268)
		case (_, 3, 3): return usual ? Expected(chart: 158, legend: true) : Expected(chart: 268)
		case (_, 4, 3): return Expected(chart: 158, legend: true)
		case (_, 6, 2): return usual ? Expected(chart: 90, legend: true) : Expected(chart: 156)
		default: return Expected(chart: usual ? 202 : 180, legend: true)
		}
	}

	@MainActor final class Frames {
		var all: [String: CGRect] = [:]
		var chart: CGRect? { all["customReport.chart"] }
		var ring: CGRect? { all["customReport.ring"] }
		var legend: CGRect? { all["customReport.legend"] }
		var entries: CGRect? { all["customReport.legend.entries"] }
		var names: [CGRect] { all.filter { $0.key.hasPrefix("customReport.name.") }.map(\.value) }
		func entry(_ name: String) -> CGRect? { all["customReport.legend.entry.\(name.lowercased())"] }
	}

	/// A legend entry's width as SwiftUI sets it with nothing cut.
	static func wholeWidth(_ name: String) -> CGFloat {
		NSHostingView(rootView: HStack(spacing: Spacing.s2) {
			Circle().frame(width: 10, height: 10)
			Text(name).lineLimit(1)
		}.font(.text(.caption)).fixedSize()).fittingSize.width
	}

	private func expectEveryEntryWhole(_ frames: Frames, names: [String], _ label: String) {
		guard frames.legend != nil else { return }
		for name in names {
			guard let entry = frames.entry(name) else {
				Issue.record("\(label): \(name) is missing from the legend")
				continue
			}
			#expect(entry.width >= Self.wholeWidth(name) - 0.5, "\(label): \(name) shows whole, \(entry.width) of \(Self.wholeWidth(name)) pt")
		}
	}

	nonisolated static let cases: [(Graph, Int64, Int64, Page)] = Graph.allCases.flatMap { graph in
		[Int64(2), 3, 4, 6].flatMap { columns in
			[Int64(1), 2, 3].flatMap { rows in Page.allCases.map { (graph, columns, rows, $0) } }
		}
	}

	@Test(arguments: cases)
	func theChartKeepsItsRoomAndTheLegendShowsWholeOrNotAtAll(graph: Graph, columns: Int64, rows: Int64, page: Page) async throws {
		let size = CGSize(width: CGFloat(columns) * page.column + CGFloat(columns - 1) * DashboardGrid.gap, height: DashboardGrid.height(rows))
		let off = try await draw(graph, size: size, withoutColor: false)
		let on = try await draw(graph, size: size, withoutColor: true)
		let label = "\(graph) \(columns)x\(rows) \(page)"
		let measured = { (frames: Frames) -> CGFloat in
			graph == .donut ? frames.ring.map { min($0.width, $0.height) } ?? 0 : frames.chart?.height ?? 0
		}
		let least = min(CardChartRoom.leastChart, measured(off))
		#expect(measured(on) >= least - 0.5, "\(label): the chart keeps \(least) pt, not \(measured(on))")

		let wanted = Self.expected(graph, columns: columns, rows: rows, page: page)
		#expect(abs(measured(on) - wanted.chart) <= 2, "\(label): the table says \(wanted.chart) pt, drawn \(measured(on))")
		#expect(on.names.count == wanted.names, "\(label): \(on.names.count) names, the table says \(wanted.names)")
		#expect((on.legend != nil) == wanted.legend, "\(label): legend \(on.legend != nil), the table says \(wanted.legend)")
		#expect(off.legend == nil && off.names.isEmpty, "\(label): nothing extra with the setting off")

		let card = CGRect(origin: .zero, size: size)
		expectEveryEntryWhole(on, names: Self.names, label)
		if let legend = on.legend, let entries = on.entries {
			#expect(entries.height <= legend.height + 0.5, "\(label): every legend row shows: \(entries) in \(legend)")
			#expect(legend.maxY <= card.maxY - Spacing.s4 + 0.5, "\(label): the legend stays inside the card: \(legend)")
		}
		for name in on.names {
			#expect(name.width <= DonutLabels.mostNameWidth + 0.5, "\(label): a name is at most 72 pt: \(name)")
			#expect(card.contains(name.insetBy(dx: 0.5, dy: 0.5)), "\(label): \(name) stays inside the card")
		}
	}

	@Test func oneLongNameAtFourByTwoKeepsTheNamesAndARingOfAtLeast88() async throws {
		let size = CGSize(width: 4 * Page.narrowest.column + 3 * DashboardGrid.gap, height: DashboardGrid.height(2))
		let frames = try await draw(.donut, size: size, withoutColor: true, names: ["Rent and every utility the flat has"] + Self.names.dropFirst())
		let ring = try #require(frames.ring)
		#expect(min(ring.width, ring.height) >= 88 - 0.5, "the ring keeps 88: \(ring)")
		let long = try #require(frames.all["customReport.name.0"], "the long name still shows")
		#expect(long.width <= DonutLabels.mostNameWidth + 0.5, "and truncates at 72 pt: \(long)")
		#expect(frames.names.count == 4, "Gas moves up to face its slice: \(frames.names.count) names")
	}

	@Test func aLegendRowIsAsTallAsItsText() {
		let row = NSHostingView(rootView: HStack(spacing: Spacing.s2) {
			Circle().frame(width: 10, height: 10)
			Text("Groceries").lineLimit(1)
		}.font(.text(.caption)).fixedSize())
		#expect(row.fittingSize.height == CardChartRoom.legendRow, "\(row.fittingSize.height) pt")
	}

	@Test(arguments: [(Graph.donut, Int64(4)), (.line, 4), (.donut, 6), (.line, 6)])
	func oneLongLegendNameWidensEveryColumnOrLeavesTheLegendOut(graph: Graph, columns: Int64) async throws {
		let names = Array(Self.names.dropLast()) + ["Streaming services and memberships"]
		let size = CGSize(width: CGFloat(columns) * Page.usual.column + CGFloat(columns - 1) * DashboardGrid.gap, height: DashboardGrid.height(3))
		let frames = try await draw(graph, size: size, withoutColor: true, names: names)
		let label = "\(graph) \(columns)x3"
		let chart = graph == .donut ? frames.ring.map { min($0.width, $0.height) } ?? 0 : frames.chart?.height ?? 0
		#expect(chart >= 88 - 0.5, "\(label): the chart keeps 88, not \(chart)")
		expectEveryEntryWhole(frames, names: names, label)
		if columns == 4 {
			#expect(frames.legend == nil, "\(label): one column of ten doesn't fit, so no legend")
		} else {
			let legend = try #require(frames.legend, "\(label): two wide columns still fit")
			#expect(legend.height <= 5 * CardChartRoom.legendRow + 4 * CardChartRoom.legendRowGap + 0.5)
		}
	}

	@Test func aDonutWithFourLargeGroupsHasNoLegend() async throws {
		let size = CGSize(width: 6 * Page.usual.column + 5 * DashboardGrid.gap, height: DashboardGrid.height(3))
		let frames = try await draw(.donut, size: size, withoutColor: true, names: Array(Self.names.prefix(4)), sizes: [400_000, 300_000, 200_000, 100_000])
		#expect(frames.names.count == 4)
		#expect(frames.legend == nil, "every slice is named, so the legend says nothing more")
	}

	static func card(_ graph: Graph, names: [String] = names, sizes: [Int64] = sizes) -> CustomReportView {
		let months = (6...11).map { Month(year: 2026, month: $0) }
		let balances = { (amount: Int64) in
			CustomReportBalances(totalAssets: 0, totalDebts: amount, netAssets: 0, netDebts: amount, totalTotals: amount)
		}
		let cell = { (month: Month, amount: Int64) in
			CustomReportCell(interval: String(format: "%04d-%02d", month.year, month.month), start: month.firstDay, end: month.lastDay, amount: amount, balances: balances(amount), change: 0)
		}
		let groups = zip(names, sizes).map { name, size in
			CustomReportGroup(id: name.lowercased(), name: name, uncategorized: nil, amount: -size, balances: balances(-size), intervals: months.map { cell($0, -size / 6) })
		}
		let intervals = months.enumerated().map { index, month in
			CustomReportInterval(
				interval: cell(month, groups.reduce(0) { $0 + $1.intervals[index].amount }),
				stacked: groups.map { StackedAmount(key: $0.id, amount: $0.intervals[index].amount) }
			)
		}
		let total = groups.reduce(0) { $0 + $1.amount }
		let settings = StubReports.settings(id: "room", name: "Spending by envelope", groupBy: .category, totalMode: graph == .donut, graph: graph.rawValue)
		return CustomReportView(settings: settings, data: CustomReportData(start: "2026-06-01", end: "2026-11-30", groups: groups, intervals: intervals, total: total, totals: balances(total)), problem: nil)
	}

	private func draw(_ graph: Graph, size: CGSize, withoutColor: Bool, names: [String] = names, sizes: [Int64] = sizes) async throws -> Frames {
		let card = DashboardCard(id: "room", kind: .customReport, rawKind: "custom-report", x: 0, y: 0, width: 4, height: 2, config: .empty, content: .customReport(report: Self.card(graph, names: names, sizes: sizes)))
		let frames = Frames()
		let host = NSHostingView(rootView: DashboardCardFace(card: card, format: MoneyFormat(currencySymbol: "$"))
			.frame(width: size.width, height: size.height)
			.environment(\.withoutColorOverride, withoutColor)
			.environment(\.frameReported) { id, reported in frames.all[id] = reported })
		host.frame.size = size
		let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.contentView = host
		defer { window.close() }
		let key = graph == .donut ? "customReport.ring" : "customReport.chart"
		for _ in 0..<50 where frames.all[key] == nil {
			host.layoutSubtreeIfNeeded()
			try await Task.sleep(for: .milliseconds(20))
		}
		host.layoutSubtreeIfNeeded()
		try await Task.sleep(for: .milliseconds(60))
		try #require(frames.all[key] != nil, "the chart draws at \(size)")
		return frames
	}
}
