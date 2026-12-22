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

	@Test func nearestPicksTheClosestDay() throws {
		let plot = try #require(BalanceGraph.Plot(Self.december))
		let calendar = Calendar(identifier: .gregorian)
		let tenth = try #require(CivilDate.date("2026-12-10", calendar: calendar))
		let twentyFourth = try #require(CivilDate.date("2026-12-24", calendar: calendar))
		#expect(plot.nearest(tenth).point.date == "2026-12-15")
		#expect(plot.nearest(twentyFourth).point.date == "2026-12-31")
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
}
