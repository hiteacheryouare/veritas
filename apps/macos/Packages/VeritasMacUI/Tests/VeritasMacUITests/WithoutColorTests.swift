import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// Differentiate Without Color, switched with the override a test can set.
@MainActor
@Suite(.processGlobals)
struct WithoutColorTests {
	@Test func expensesAreOutlinedOnlyWithTheSettingOn() {
		#expect(BarFill.expenses(withoutColor: false).fill == .solid)
		guard case .outlined = BarFill.expenses(withoutColor: true).fill else {
			Issue.record("with the setting on, expenses are a soft bar inside an edge")
			return
		}
	}

	@Test func aSelectedRowLooksAsItDidWithTheSettingOff() throws {
		let row = Text("Groceries").frame(width: 160, height: 28).background(Color.accentSoft)
		// After other suites, the first picture this process draws can come out a few pixels different, so one is thrown away.
		_ = try pixels(row)
		let before = try pixels(row)
		let off = try pixels(row.selectionOutline(true).environment(\.withoutColorOverride, false))
		let on = try pixels(row.selectionOutline(true).environment(\.withoutColorOverride, true))
		#expect(off == before)
		#expect(on != before, "the ring goes round the selected row")
	}

	@Test func anUnselectedRowHasNoRingEvenWithTheSettingOn() throws {
		let row = Text("Groceries").frame(width: 160, height: 28)
		#expect(try pixels(row.selectionOutline(false).environment(\.withoutColorOverride, true)) == pixels(row))
	}

	@Test func donutNamesSitOutsideTheRingAndNeverOverlap() {
		let sizes: [Double] = [6_000, 1_500, 40, 30, 20, 10, 900, 15, 5, 1_200]
		let center = CGPoint(x: 200, y: 120)
		let placed = DonutLabels.place(sizes, center: center, radius: 80)
		#expect(Set(placed.map(\.index)) == Set(sizes.indices), "every slice is named")
		for side in [true, false] {
			let ys = placed.filter { $0.isRight == side }.map(\.point.y).sorted()
			for (upper, lower) in zip(ys, ys.dropFirst()) {
				#expect(lower - upper >= DonutLabels.lineHeight - 0.001, "names on one side are a line apart: \(ys)")
			}
		}
		for label in placed {
			#expect(label.isRight ? label.point.x >= center.x : label.point.x <= center.x, "beside its own side of the ring")
		}
		#expect(DonutLabels.place([0, 0], center: center, radius: 80).isEmpty)
	}

	@MainActor private final class Frames {
		var chart = CGRect.null
	}

	@Test(arguments: [false, true])
	func aSmallStackedNetWorthCardKeepsItsChartWithTwelveAccounts(withoutColor: Bool) async throws {
		let series = (0..<12).map { NetWorthCardSeries(accountId: "a\($0)", name: "Account \($0 + 1)", points: [100_000, 120_000], color: UInt8($0)) }
		let points = ["2026-10-01", "2026-11-01"].map { NetWorthCardPoint(start: $0, netWorth: 1_200_000, assets: 1_200_000, debt: 0, change: 0) }
		var config = WidgetConfig.empty
		config.mode = "stacked"
		let content = WidgetView.netWorth(
			range: WidgetRange(start: "2026-10-01", end: "2026-11-30", mode: "static"), interval: .monthly, points: points,
			netWorth: 1_440_000, change: 240_000, lowest: nil, highest: nil, hasNegative: false, accounts: series.map(\.accountId), series: series
		)
		let card = DashboardCard(id: "n", kind: .netWorth, rawKind: "net-worth-card", x: 0, y: 0, width: 3, height: 2, config: config, content: content)
		let size = card.minimumSize
		let frame = CardPreview.frame(size)
		let frames = Frames()
		let host = NSHostingView(rootView: CardPreview(card: card, format: MoneyFormat(currencySymbol: ""), size: size)
			.environment(\.withoutColorOverride, withoutColor)
			.environment(\.frameReported) { id, reported in if id == "widget.netWorth.chart" { frames.chart = reported } }
			.frame(width: frame.width, height: frame.height))
		host.frame.size = frame
		let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.contentView = host
		defer { window.close() }
		for _ in 0..<50 where frames.chart.isNull {
			host.layoutSubtreeIfNeeded()
			try await Task.sleep(for: .milliseconds(20))
		}
		try #require(!frames.chart.isNull)
		#expect(frames.chart.height >= 64 - 0.5, "the chart keeps its height and the legend scrolls: \(frames.chart)")
	}

	private func pixels(_ view: some View) throws -> Data {
		let renderer = ImageRenderer(content: view.environment(\.colorScheme, .light))
		renderer.scale = 2
		let image = try #require(renderer.nsImage)
		let bitmap = try #require(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
		return try #require(bitmap.representation(using: .png, properties: [:]))
	}
}
