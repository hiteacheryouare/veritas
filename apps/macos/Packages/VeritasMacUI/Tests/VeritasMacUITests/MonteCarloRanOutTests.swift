import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// The years after a run's money ran out: the stub marks them as the core does, the hovers say what
/// happened in them, and the cash flow legend keys their bars only when the run has them.
@MainActor
@Suite(.serialized, .processGlobals)
struct MonteCarloRanOutTests {
	static let noOneOff = "The money ran out in an earlier year, so nothing came out of the pots, and only income could go toward spending."
	static let withOneOff = "The money ran out in an earlier year, so nothing came out of the pots. Income could go only toward spending, not one-off withdrawals."
	static let pots = "The money ran out in an earlier year, so this run stops following every pot, even a locked one that may still hold money."

	@Test func theFirstShortYearFailsAndTheLaterOnesComeAfter() throws {
		let years = try StubDashboards.run("montecarlo", percentile: 0.5, runsOut: true).years
		let first = try #require(years.firstIndex { $0.isFailure }, "the smaller plan runs out")
		#expect(years.filter { $0.isFailure }.count == 1)
		#expect(!years[first].afterDepletion)
		#expect(years[..<first].allSatisfy { !$0.afterDepletion })
		#expect(years[(first + 1)...].allSatisfy { $0.afterDepletion && !$0.isFailure })
		let lasting = try StubDashboards.run("montecarlo", percentile: 0.5).years
		#expect(lasting.allSatisfy { !$0.isFailure && !$0.afterDepletion })
	}

	@Test func theCashflowHoverSaysWhatIncomeCouldGoTo() throws {
		let cashflow = try StubDashboards.run("montecarlo", percentile: 0.5, runsOut: true).cashflow
		let series = cashflow.inflow + cashflow.outflow
		let before = try #require(cashflow.points.first { !$0.afterDepletion })
		#expect(MonteCarloReportWords.unfundedNote(before, series: series) == nil)
		var after = try #require(cashflow.points.first { $0.afterDepletion })
		#expect(MonteCarloReportWords.unfundedNote(after, series: series) == Self.noOneOff)
		let oneOff = try #require(series.firstIndex { $0.kind == .lumpSum })
		after.amounts[oneOff] = -1_500_000
		#expect(MonteCarloReportWords.unfundedNote(after, series: series) == Self.withOneOff)
		let lasting = try StubDashboards.run("montecarlo", percentile: 0.5).cashflow
		#expect(lasting.points.allSatisfy { MonteCarloReportWords.unfundedNote($0, series: series) == nil })
	}

	@Test func thePotsHoverSaysTheRunStopsFollowingThePots() throws {
		let points = try StubDashboards.run("montecarlo", percentile: 0.5, runsOut: true).potBalances
		let before = try #require(points.first { !$0.afterDepletion })
		#expect(MonteCarloReportWords.potsRanOutNote(before) == nil)
		let after = try #require(points.first { $0.afterDepletion })
		#expect(MonteCarloReportWords.potsRanOutNote(after) == Self.pots)
		let lasting = try StubDashboards.run("montecarlo", percentile: 0.5).potBalances
		#expect(lasting.allSatisfy { MonteCarloReportWords.potsRanOutNote($0) == nil })
	}

	@Test func theKeyTakesTheFirstUnfundedSpendingBar() throws {
		let cashflow = try StubDashboards.run("montecarlo", percentile: 0.5, runsOut: true).cashflow
		let series = cashflow.inflow + cashflow.outflow
		let first = try #require(cashflow.firstUnfunded)
		#expect(series[first].kind == .phase, "planned spending comes before the one-off in money out")
		#expect(try StubDashboards.run("montecarlo", percentile: 0.5).cashflow.firstUnfunded == nil)
	}

	/// Drawn in a window, with the setting off and on: the legend's last Money out entry only when the run ran out.
	@Test(arguments: [false, true], [false, true])
	func theLegendKeysTheYearsAfterOnlyWhenThereAreSome(runsOut: Bool, withoutColor: Bool) async throws {
		let frames = MonthAxisTests.Frames()
		let run = try StubDashboards.run("montecarlo", percentile: 0.5, runsOut: runsOut)
		let last = try #require(run.cashflow.outflow.last)
		let lastOut = "monteCarlo.key.\(MonteCarloReportWords.label(last, pots: run.pots))"
		let chart = CashflowChart(run: run, format: MoneyFormat(currencySymbol: "$"))
			.frame(width: 760, height: 360)
			.environment(\.withoutColorOverride, withoutColor)
			.environment(\.frameReported) { id, rect in frames.all[id] = rect }
		let host = NSHostingView(rootView: chart.background(.surfaceWindow))
		host.frame.size = CGSize(width: 760, height: 360)
		let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.contentView = host
		defer { window.close() }
		for _ in 0..<50 where frames.all[lastOut] == nil {
			host.layoutSubtreeIfNeeded()
			try await Task.sleep(for: .milliseconds(20))
		}
		host.layoutSubtreeIfNeeded()
		let house = try #require(frames.all[lastOut], "Money out's legend is drawn")
		let key = frames.all["monteCarlo.key.\(MonteCarloReportWords.afterRanOut)"]
		if runsOut {
			let key = try #require(key, "a run that ran out keys the years after")
			#expect(key.minX > house.minX || key.minY > house.minY, "it comes after Money out's own entries")
		} else {
			#expect(key == nil, "a run that lasted has no such bars to key")
		}
	}
}
