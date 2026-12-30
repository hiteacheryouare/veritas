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
		let before = try pixels(row)
		let off = try pixels(row.selectionOutline(true).environment(\.withoutColorOverride, false))
		let on = try pixels(row.selectionOutline(true).environment(\.withoutColorOverride, true))
		#expect(try changed(off, before) < 40, "at most the text's edges, which the renderer can shade differently between pictures")
		#expect(try changed(on, before) > 1_000, "the ring goes round the selected row")
	}

	@Test func anUnselectedRowHasNoRingEvenWithTheSettingOn() throws {
		let row = Text("Groceries").frame(width: 160, height: 28)
		#expect(try changed(pixels(row.selectionOutline(false).environment(\.withoutColorOverride, true)), pixels(row)) < 40)
	}

	private func expectClearOfTheRing(_ placed: [DonutLabels.Placed], center: CGPoint, radius: CGFloat, within height: ClosedRange<CGFloat>) {
		for side in [true, false] {
			let ys = placed.filter { $0.isRight == side }.map(\.point.y).sorted()
			for (upper, lower) in zip(ys, ys.dropFirst()) {
				#expect(lower - upper >= DonutLabels.lineHeight - 0.001, "names on one side are a line apart: \(ys)")
			}
		}
		for label in placed {
			let half = DonutLabels.lineHeight / 2
			#expect(label.isRight ? label.point.x >= center.x : label.point.x <= center.x, "beside its own side of the ring")
			#expect(hypot(label.point.x - center.x, label.point.y - center.y) >= radius, "\(label.index) starts outside the ring")
			let nearest = CGPoint(x: label.point.x, y: min(max(center.y, label.point.y - half), label.point.y + half))
			#expect(hypot(nearest.x - center.x, nearest.y - center.y) >= radius - 0.001, "no part of \(label.index)'s line covers the ring")
			#expect(label.point.y - half >= height.lowerBound - 0.001 && label.point.y + half <= height.upperBound + 0.001, "inside the card")
		}
	}

	@Test func donutNamesSitOutsideTheRingAndNeverOverlap() {
		let sizes: [Double] = [6_000, 1_500, 1_200, 900, 40, 30, 20, 15, 10, 5]
		let center = CGPoint(x: 200, y: 120)
		let placed = DonutLabels.place(sizes, center: center, radius: 80, within: 0...240)
		#expect(Set(placed.map(\.index)) == Set(sizes.indices), "every slice is named")
		expectClearOfTheRing(placed, center: center, radius: 80, within: 0...240)
		#expect(DonutLabels.place([0, 0], center: center, radius: 80, within: 0...240).isEmpty)
	}

	@Test func aLongRunOfNamesStaysInsideAShortCardAndTheSmallestGoUnnamed() {
		let sizes: [Double] = [6_000] + (1...29).map { Double(30 - $0) }
		let center = CGPoint(x: 200, y: 60)
		let placed = DonutLabels.place(sizes, center: center, radius: 50, within: 0...120)
		expectClearOfTheRing(placed, center: center, radius: 50, within: 0...120)
		#expect(placed.contains { $0.index == 0 }, "the biggest slice keeps its name")
		let unnamed = Set(sizes.indices).subtracting(placed.map(\.index))
		#expect(!unnamed.isEmpty, "seven lines a side can't hold thirty names")
		let leftNamed = placed.filter { !$0.isRight }.map { sizes[$0.index] }
		#expect(leftNamed.count == 7, "the small slices all sit on the left, and fill its lines")
		#expect(unnamed.allSatisfy { sizes[$0] <= leftNamed.min()! }, "only the smallest go unnamed")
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

	/// How many pixels differ between two pictures of the same size.
	private func changed(_ first: Data, _ second: Data) throws -> Int {
		let (a, b) = (try #require(NSBitmapImageRep(data: first)), try #require(NSBitmapImageRep(data: second)))
		try #require(a.pixelsWide == b.pixelsWide && a.pixelsHigh == b.pixelsHigh)
		var count = 0
		for y in 0..<a.pixelsHigh {
			for x in 0..<a.pixelsWide where a.colorAt(x: x, y: y) != b.colorAt(x: x, y: y) { count += 1 }
		}
		return count
	}
}
