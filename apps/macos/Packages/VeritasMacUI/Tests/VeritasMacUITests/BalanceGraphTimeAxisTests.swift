import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// The core sends the period's first and last day and the days with activity
/// between them. The graph has to lay those days out by date across the whole
/// period, not side by side as categories in the middle of the plot.
@MainActor
struct BalanceGraphTimeAxisTests {
	private static let december = BalanceHistory(points: [
		BalancePoint(date: "2026-12-01", balance: 120_000),
		BalancePoint(date: "2026-12-15", balance: 64_000),
		BalancePoint(date: "2026-12-31", balance: 188_000)
	], change: nil)

	@Test func daysSitAcrossThePeriodByDate() throws {
		let plot = try #require(BalanceGraph.Plot(Self.december))
		let positions = plot.days.map(plot.position)
		#expect(positions[0] == 0, "the first day is the left edge")
		#expect(abs(positions[1] - 14.0 / 30.0) < 1e-9, "the 15th is 14 of December's 30 day steps in: \(positions[1])")
		#expect(positions[2] == 1, "the last day is the right edge")
	}

	@Test func aDaylightSavingChangeDoesntMoveADay() throws {
		let march = BalanceHistory(points: [
			BalancePoint(date: "2026-03-01", balance: 0),
			BalancePoint(date: "2026-03-09", balance: 1),
			BalancePoint(date: "2026-03-31", balance: 2)
		], change: nil)
		let plot = try #require(BalanceGraph.Plot(march))
		#expect(abs(plot.position(of: plot.days[1]) - 8.0 / 30.0) < 1e-9)
	}

	@Test func aHistoryThatCantSpanAPeriodDrawsNothing() {
		#expect(BalanceGraph.Plot(BalanceHistory(points: [BalancePoint(date: "2026-12-01", balance: 1)], change: nil)) == nil)
		#expect(BalanceGraph.Plot(BalanceHistory(points: [BalancePoint(date: "2026-12-01", balance: 1), BalancePoint(date: "2026-12-01", balance: 2)], change: nil)) == nil)
		#expect(BalanceGraph.Plot(BalanceHistory(points: [BalancePoint(date: "2026-12-01", balance: 1), BalancePoint(date: "soon", balance: 2)], change: nil)) == nil)
	}

	@Test func hoverReadsTheDayWhoseBalanceTheLineHolds() throws {
		let plot = try #require(BalanceGraph.Plot(Self.december))
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = .gmt
		func at(_ day: String, hour: Int = 0) throws -> Date {
			try #require(CivilDate.date(day, calendar: calendar)).addingTimeInterval(Double(hour) * 3600)
		}
		#expect(plot.day(holding: try at("2026-12-14", hour: 23)).point.date == "2026-12-01", "late on the 14th is still the 1st's balance")
		#expect(plot.day(holding: try at("2026-12-15")).point.date == "2026-12-15")
		#expect(plot.day(holding: try at("2026-12-30")).point.date == "2026-12-15")
		#expect(plot.day(holding: try at("2026-12-31")).point.date == "2026-12-31")
	}

	/// Each point is an end-of-day balance, so the line holds it flat until the next
	/// day with activity and steps there: a payment on the 15th can't show on the 8th.
	@Test func eachBalanceHoldsUntilTheNextDayWithActivity() throws {
		let history = BalanceHistory(points: [
			BalancePoint(date: "2026-12-01", balance: 100_000),
			BalancePoint(date: "2026-12-15", balance: 60_000),
			BalancePoint(date: "2026-12-31", balance: 60_000)
		], change: nil)
		let width: CGFloat = 760
		let height: CGFloat = 120
		let plotWidth = width - 140
		let bitmap = try Self.draw(history, width: width, height: height)
		let scale = CGFloat(bitmap.pixelsWide) / width

		func top(onDay day: Double) throws -> CGFloat {
			let x = Int(plotWidth * CGFloat((day - 1) / 30) * scale)
			let y = try #require((0..<bitmap.pixelsHigh).first { y in Self.isDrawn(bitmap.colorAt(x: x, y: y)) }, "the graph draws on day \(day)")
			return CGFloat(y) / scale
		}
		let domain = BalanceGraph.domain([1000, 600])
		func expected(_ dollars: Double) -> CGFloat { height * CGFloat((domain.upperBound - dollars) / (domain.upperBound - domain.lowerBound)) }
		let eighth = try top(onDay: 8)
		let twentySecond = try top(onDay: 22)
		#expect(abs(eighth - expected(1000)) < 6, "Dec 8 still shows the 1st's 1,000.00: line at \(eighth), 1,000.00 is at \(expected(1000)), 600.00 at \(expected(600))")
		#expect(abs(twentySecond - expected(600)) < 6, "Dec 22 shows 600.00 after the payment: line at \(twentySecond), 600.00 is at \(expected(600))")
	}

	/// ST-9.10: paying a loan down draws a falling line. The same balances on any other account rise.
	@Test func aLoansLineFallsAsItsDebtIsPaid() throws {
		let history = BalanceHistory(points: [
			BalancePoint(date: "2026-12-01", balance: -100_000),
			BalancePoint(date: "2026-12-15", balance: -60_000),
			BalancePoint(date: "2026-12-31", balance: -60_000)
		], change: BalanceChange(tenths: 400, debt: DebtChange(tenths: 400, way: .less)))
		let plot = try #require(BalanceGraph.Plot(history, reversed: true))
		#expect(plot.days.map(\.y) == [1000, 600, 600])
		#expect(plot.days.map(\.point.balance) == [-100_000, -60_000, -60_000], "what hover reads keeps its sign")

		let (width, height): (CGFloat, CGFloat) = (760, 120)
		/// The strongest ink in the column is the line; the area under or over it is faint.
		func line(onDay day: Double, isLoan: Bool) throws -> Int {
			let bitmap = try Self.draw(history, width: width, height: height, isLiability: true, isLoan: isLoan)
			let x = Int((width - 140) * CGFloat((day - 1) / 30) * CGFloat(bitmap.pixelsWide) / width)
			let shades = (0..<bitmap.pixelsHigh).map { bitmap.colorAt(x: x, y: $0)?.usingColorSpace(.sRGB)?.greenComponent ?? 1 }
			return try #require(shades.indices.min { shades[$0] < shades[$1] })
		}
		let (early, late) = (try line(onDay: 8, isLoan: true), try line(onDay: 22, isLoan: true))
		#expect(early < late, "the line is \(early) px down before the payment and \(late) after it")
		let (cardEarly, cardLate) = (try line(onDay: 8, isLoan: false), try line(onDay: 22, isLoan: false))
		#expect(cardEarly > cardLate, "a card's still rises toward zero")
	}

	private static func draw(_ history: BalanceHistory, width: CGFloat, height: CGFloat, isLiability: Bool = false, isLoan: Bool = false) throws -> NSBitmapImageRep {
		let host = NSHostingView(rootView: BalanceGraph(history: history, format: MoneyFormat(), isLiability: isLiability, isLoan: isLoan)
			.frame(width: width, height: height)
			.background(Color.white))
		host.frame.size = CGSize(width: width, height: height)
		let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.appearance = NSAppearance(named: .aqua)
		window.contentView = host
		defer { window.close() }
		host.layoutSubtreeIfNeeded()
		RunLoop.main.run(until: .now.addingTimeInterval(0.3))
		let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
		host.cacheDisplay(in: host.bounds, to: bitmap)
		return bitmap
	}

	private static func isDrawn(_ color: NSColor?) -> Bool {
		guard let color = color?.usingColorSpace(.sRGB) else { return false }
		return color.redComponent < 0.97 || color.greenComponent < 0.97 || color.blueComponent < 0.97
	}

	/// Draws the graph and reads where the line and its area landed: from the
	/// plot's left edge to its right edge, not a block in the middle.
	@Test func theDrawnGraphRunsEdgeToEdge() throws {
		let width: CGFloat = 760
		let height: CGFloat = 120
		let plotWidth = width - 140
		let host = NSHostingView(rootView: BalanceGraph(history: Self.december, format: MoneyFormat())
			.frame(width: width, height: height)
			.background(Color.white))
		host.frame.size = CGSize(width: width, height: height)
		let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.appearance = NSAppearance(named: .aqua)
		window.contentView = host
		defer { window.close() }
		host.layoutSubtreeIfNeeded()
		RunLoop.main.run(until: .now.addingTimeInterval(0.3))
		let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
		host.cacheDisplay(in: host.bounds, to: bitmap)
		let scale = CGFloat(bitmap.pixelsWide) / width

		func isDrawn(column x: Int) -> Bool {
			(0..<bitmap.pixelsHigh).contains { y in
				guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
				return color.redComponent < 0.97 || color.greenComponent < 0.97 || color.blueComponent < 0.97
			}
		}
		let columns = (0..<Int(plotWidth * scale)).filter(isDrawn)
		let left = try #require(columns.first, "the graph drew something")
		let right = try #require(columns.last)
		#expect(CGFloat(left) / scale <= 4, "the line starts at the plot's left edge, not \(CGFloat(left) / scale) pt in")
		#expect(CGFloat(right) / scale >= plotWidth - 4, "and runs to its right edge, not \(CGFloat(right) / scale) of \(plotWidth) pt")
	}

	/// A pointer at rest sends no hover event, so an edit or another range under it has to take the old balance away.
	@Test func aNewHistoryTakesTheHoveredBalanceAway() async throws {
		let hover = BalanceGraph.Hover()
		let spot = BalanceGraph.Hover.Spot(point: Self.december.points[1], position: CGPoint(x: 280, y: 40))
		func graph(_ history: BalanceHistory?, isLiability: Bool = false) -> BalanceGraph {
			BalanceGraph(history: history, format: MoneyFormat(), isLiability: isLiability, hover: hover)
		}
		let host = NSHostingView(rootView: graph(Self.december))
		host.frame.size = CGSize(width: 760, height: 120)
		let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.contentView = host
		defer { window.close() }
		func settle() async throws {
			for _ in 0..<20 {
				host.layoutSubtreeIfNeeded()
				try await Task.sleep(for: .milliseconds(10))
			}
		}
		try await settle()

		hover.spot = spot
		host.rootView = graph(Self.december, isLiability: true)
		try await settle()
		#expect(hover.spot == spot, "the same balances leave it alone")

		var edited = Self.december
		edited.points[1].balance = 50_000
		for next in [edited, BalanceHistory(points: Array(edited.points.dropFirst()), change: nil), nil] {
			hover.spot = spot
			host.rootView = graph(next)
			try await settle()
			#expect(hover.spot == nil)
		}
	}

	/// The callout stays inside the graph, under the balances above it, and beside
	/// the hovered day's rule so the day it reads stays in sight.
	@Test(arguments: [CGFloat(0), 40, 300, 560, 600])
	func theHoverCalloutStaysInTheGraphBesideTheDay(x: CGFloat) {
		let size = CGSize(width: 110, height: 40)
		let width: CGFloat = 600
		let centre = BalanceGraph.calloutCenter(x: x, size: size, width: width)
		let frame = CGRect(x: centre.x - size.width / 2, y: centre.y - size.height / 2, width: size.width, height: size.height)
		#expect(frame.minY >= 0, "at \(x) it rises to \(frame.minY), over the balances above the graph")
		#expect(frame.minX >= 0 && frame.maxX <= width, "at \(x) it runs \(frame.minX)...\(frame.maxX) in a \(width) graph")
		#expect(!(frame.minX < x && x < frame.maxX), "at \(x) it covers the day's rule: \(frame.minX)...\(frame.maxX)")
	}
}
