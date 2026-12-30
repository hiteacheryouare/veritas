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

	static let tenSlices: [Double] = [600_000, 150_000, 120_000, 90_000, 4_000, 3_000, 2_000, 1_500, 1_000, 500]

	/// Checks every rule a placed name must meet, worked out here rather than read back from `DonutLabels`.
	private func expectNamesFollowTheRules(_ placed: [DonutLabels.Placed], sizes: [Double], center: CGPoint, radius: CGFloat, within height: ClosedRange<CGFloat>, mostShift: CGFloat = 8) {
		let whole = sizes.reduce(0, +)
		let half = DonutLabels.lineHeight / 2
		for side in [true, false] {
			let ys = placed.filter { $0.isRight == side }.map(\.point.y).sorted()
			for (upper, lower) in zip(ys, ys.dropFirst()) {
				#expect(lower - upper >= DonutLabels.lineHeight - 0.001, "names on one side are a line apart: \(ys)")
			}
		}
		for label in placed {
			let start = sizes[..<label.index].reduce(0, +) / whole
			let end = start + sizes[label.index] / whole
			let middle = 2 * Double.pi * (start + end) / 2 - Double.pi / 2
			#expect(label.isRight == (cos(middle) >= 0), "\(label.index) is on its slice's side")
			let wanted = center.y + CGFloat(sin(middle)) * (radius + 4)
			#expect(abs(label.point.y - wanted) <= mostShift + 0.001, "\(label.index) moved \(abs(label.point.y - wanted)) pt")
			let (lineTop, lineBottom): (CGFloat, CGFloat) = (label.point.y - half, label.point.y + half)
			#expect(lineTop >= height.lowerBound - 0.001, "inside the chart")
			#expect(lineBottom <= height.upperBound + 0.001, "inside the chart")
			let length: CGFloat = DonutLabels.width - 8
			let left: CGFloat = label.isRight ? label.point.x : label.point.x - length
			let nearestX: CGFloat = min(max(center.x, left), left + length)
			let nearestY: CGFloat = min(max(center.y, lineTop), lineBottom)
			let (dx, dy) = (Double(nearestX - center.x), Double(nearestY - center.y))
			#expect((dx * dx + dy * dy).squareRoot() >= Double(radius) - 0.001, "no part of \(label.index)'s line covers the ring")
			var turn: Double = (atan2(dy, dx) + Double.pi / 2) / (2 * Double.pi)
			turn -= turn.rounded(.down)
			#expect((start...end).contains(turn) || (start...end).contains(turn + 1), "\(label.index)'s line faces its own slice, \(start)...\(end), not \(turn)")
			#expect(CGFloat(end - start) * 2 * .pi * radius >= 16, "\(label.index)'s arc is long enough for a name")
		}
	}

	@Test func donutNamesSitOutsideTheRingAndNeverOverlap() {
		let sizes: [Double] = [6_000, 1_500, 1_200, 900, 40, 30, 20, 15, 10, 5]
		let center = CGPoint(x: 200, y: 120)
		let placed = DonutLabels.place(sizes, center: center, radius: 80, within: 0...240)
		#expect(Set(placed.map(\.index)) == [0, 1, 2, 3], "only slices with room for a name get one")
		expectNamesFollowTheRules(placed, sizes: sizes, center: center, radius: 80, within: 0...240)
		#expect(DonutLabels.place([0, 0], center: center, radius: 80, within: 0...240).isEmpty)
	}

	/// The card at 520 by 320 and at 520 by 240: a 192 and a 112 pt plot.
	@Test(arguments: [(CGFloat(96), CGFloat(208)), (56, 128)])
	func theSameFourNamesAtBothSizesWithNoneMoved(radius: CGFloat, height: CGFloat) {
		let center = CGPoint(x: 260, y: height / 2)
		let placed = DonutLabels.place(Self.tenSlices, center: center, radius: radius, within: 0...height)
		#expect(placed.map(\.index) == [0, 1, 2, 3], "Rent, Groceries, Dining out and Gas, largest first")
		expectNamesFollowTheRules(placed, sizes: Self.tenSlices, center: center, radius: radius, within: 0...height, mostShift: 0)
	}

	@Test func aLongRunOfNamesStaysInsideAShortCardAndTheSmallestGoUnnamed() {
		let sizes: [Double] = [6_000] + (1...29).map { Double(30 - $0) }
		let center = CGPoint(x: 200, y: 60)
		let placed = DonutLabels.place(sizes, center: center, radius: 50, within: 0...120)
		#expect(placed.map(\.index) == [0], "only the biggest slice has room for a name")
		expectNamesFollowTheRules(placed, sizes: sizes, center: center, radius: 50, within: 0...120)
	}

	@Test func aCrowdedSideMovesANameAtMostEightPointsOrLeavesItOut() {
		let sizes: [Double] = [30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30]
		let center = CGPoint(x: 200, y: 60)
		let placed = DonutLabels.place(sizes, center: center, radius: 40, within: 0...120)
		#expect(!placed.isEmpty)
		expectNamesFollowTheRules(placed, sizes: sizes, center: center, radius: 40, within: 0...120)
	}

	@Test func slicesUnderTwoPercentLoseTheirGap() {
		#expect(DonutLabels.inset(1.99, of: 100) == 0)
		#expect(DonutLabels.inset(2, of: 100) == 1)
		#expect(Self.tenSlices.map { DonutLabels.inset($0, of: Self.tenSlices.reduce(0, +)) } == [1, 1, 1, 1, 0, 0, 0, 0, 0, 0])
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
