import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// A ten-slice donut card with Differentiate Without Color on, and once off, light and dark,
/// into target/screenshots/without-color.
@MainActor
@Suite(.processGlobals)
struct DonutScreenshotTests {
	static let output = URL(filePath: #filePath)
		.deletingLastPathComponent()
		.appending(path: "../../../../../../target/screenshots/without-color")
		.standardizedFileURL

	@Test func tenSlicesLargestFirst() throws {
		let names = ["Rent", "Groceries", "Dining out", "Gas", "Household", "Phone", "Internet", "Hobbies", "Gifts", "Subscriptions"]
		let sizes: [Int64] = [600_000, 150_000, 120_000, 90_000, 4_000, 3_000, 2_000, 1_500, 1_000, 500]
		let balances = { (amount: Int64) in
			CustomReportBalances(totalAssets: 0, totalDebts: amount, netAssets: 0, netDebts: amount, totalTotals: amount)
		}
		let groups = zip(names, sizes).map { name, size in
			CustomReportGroup(id: name.lowercased(), name: name, uncategorized: nil, amount: -size, balances: balances(-size), intervals: [])
		}
		let total = -sizes.reduce(0, +)
		let data = CustomReportData(start: "2026-11-01", end: "2026-11-30", groups: groups, intervals: [], total: total, totals: balances(total))
		let settings = StubReports.settings(id: "donut", name: "Spending by envelope", groupBy: .category, totalMode: true, graph: "DonutGraph")
		let card = { (withoutColor: Bool) in
			CustomReportCard(view: CustomReportView(settings: settings, data: data, problem: nil), format: MoneyFormat(currencySymbol: "$"))
				.padding(Spacing.s4)
				.environment(\.withoutColorOverride, withoutColor)
		}
		try render(card(true), named: "donut-card", size: CGSize(width: 520, height: 320))
		try render(card(true), named: "donut-card-short", size: CGSize(width: 520, height: 240))
		try render(card(false), named: "donut-card-setting-off", size: CGSize(width: 520, height: 320))
	}

	private func render(_ view: some View, named name: String, size: CGSize) throws {
		try FileManager.default.createDirectory(at: Self.output, withIntermediateDirectories: true)
		for (appearance, suffix) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
			let host = NSHostingView(rootView: view.background(.surfaceWindow))
			host.frame.size = size
			let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
			window.appearance = NSAppearance(named: appearance)
			window.contentView = host
			host.layoutSubtreeIfNeeded()
			RunLoop.main.run(until: .now.addingTimeInterval(0.6))
			host.layoutSubtreeIfNeeded()
			let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
			host.cacheDisplay(in: host.bounds, to: bitmap)
			let png = try #require(bitmap.representation(using: .png, properties: [:]))
			try png.write(to: Self.output.appending(path: "\(name)-\(suffix).png"))
		}
	}
}
