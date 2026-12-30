import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// The ages under a Monte Carlo chart: every fifth or tenth age, each drawn whole and centred under
/// its year, at least 8 pt from the next. The first and last ages may run past the plot into the
/// page's margin, since the chart starts and ends on them.
@MainActor
@Suite(.serialized, .processGlobals)
struct MonteCarloAgeAxisTests {
	static let narrowest = PageMinimumWidthTests.available - 2 * Spacing.s5

	/// The chart inside the page's margin, so an age past the plot has room to draw.
	@discardableResult
	static func expectAgesDrawn(
		_ run: MonteCarloRun, width: CGFloat, labelled expected: [Double], sourceLocation: SourceLocation = #_sourceLocation
	) async throws -> (plot: CGRect, labels: [AxisInk.Label]) {
		let chart = CashflowChart(run: run, format: MoneyFormat(currencySymbol: "$"))
			.frame(width: width, height: 360)
			.padding(.horizontal, Spacing.s5)
		let frames = try await MonthAxisTests.draw(chart, size: CGSize(width: width + 2 * Spacing.s5, height: 360), until: "monteCarlo.cashflow.plot")
		let plot = try #require(frames.all["monteCarlo.cashflow.plot"], "the plot reported its frame", sourceLocation: sourceLocation)
		let ages = run.cashflow.points.map(\.age)
		let shown = labelledAges(ages)
		#expect(shown == expected, "at \(Int(width)) pt: \(shown)", sourceLocation: sourceLocation)
		let labels = try shown.map { age in
			let text = CardWords.number(age)
			return AxisInk.Label(
				index: try #require(ages.firstIndex(of: age), sourceLocation: sourceLocation), width: AxisLabelWidth.figures(text, weight: .regular),
				lines: [AnyView(Text(text).font(.figures(.caption)).foregroundStyle(.textTertiary).fixedSize())]
			)
		}
		let band = plot.width / CGFloat(ages.count)
		for (left, right) in zip(labels, labels.dropFirst()) {
			let gap = CGFloat(right.index - left.index) * band - (left.width + right.width) / 2
			#expect(gap >= AxisLabelPlan.gap, "ages at \(left.index) and \(right.index) are \(gap) pt apart at \(Int(width)) pt", sourceLocation: sourceLocation)
		}
		let faults = try #require(frames.picture, sourceLocation: sourceLocation).faults(plot: plot, count: ages.count, labels: labels, reach: Spacing.s5)
		#expect(faults.isEmpty, "at \(Int(width)) pt: \(faults)", sourceLocation: sourceLocation)
		return (plot, labels)
	}

	@Test(arguments: [false, true])
	func aFortyFiveYearPlanLabelsEveryFifthAge(atTheNarrowestPage narrow: Bool) async throws {
		try await Self.expectAgesDrawn(
			try StubDashboards.run("montecarlo", percentile: 0.5), width: narrow ? Self.narrowest : 760,
			labelled: stride(from: 45, through: 85, by: 5).map(Double.init)
		)
	}

	/// From 30 to 100 on the narrowest page, "100" runs past the plot's right edge and still draws whole.
	@Test func aSeventyYearPlanDrawsItsLastAgeWhole() async throws {
		var run = try StubDashboards.run("montecarlo", percentile: 0.5)
		let template = try #require(run.cashflow.points.first)
		run.cashflow.points = (30...100).enumerated().map { offset, age in
			var point = template
			point.age = Double(age)
			point.year = template.year + UInt32(offset)
			point.afterDepletion = false
			return point
		}
		let (plot, labels) = try await Self.expectAgesDrawn(run, width: Self.narrowest, labelled: stride(from: 30, through: 100, by: 10).map(Double.init))
		let last = try #require(labels.last)
		let past = plot.minX + (CGFloat(last.index) + 0.5) * plot.width / 71 + last.width / 2 - plot.maxX
		#expect(past > 0 && past < Spacing.s5, "\"100\" runs \(past) pt past the plot, inside the page's margin")
	}
}
