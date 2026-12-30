import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// The ages under a Monte Carlo chart stay apart: a 45-year plan labels only the ages that divide by 5.
@MainActor
@Suite(.serialized, .processGlobals)
struct MonteCarloAgeAxisTests {
	@MainActor final class Frames {
		var byID: [String: CGRect] = [:]
	}

	@Test(arguments: [false, true])
	func aFortyFiveYearPlanLabelsEveryFifthAge(atTheNarrowestPage narrow: Bool) throws {
		let width = narrow ? PageMinimumWidthTests.available - 2 * Spacing.s5 : 760
		let frames = Frames()
		let chart = CashflowChart(run: try StubDashboards.run("montecarlo", percentile: 0.5), format: MoneyFormat(currencySymbol: "$"))
			.frame(width: width, height: 360)
			.environment(\.frameReported) { id, rect in frames.byID[id] = rect }
		let host = NSHostingView(rootView: chart.background(.surfaceWindow))
		host.frame.size = CGSize(width: width, height: 360)
		let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.contentView = host
		defer { window.close() }
		host.layoutSubtreeIfNeeded()
		RunLoop.main.run(until: .now.addingTimeInterval(0.6))
		host.layoutSubtreeIfNeeded()

		let plot = try #require(frames.byID["monteCarlo.cashflow.plot"], "the plot reported its frame")
		let ages = (45...89).map(String.init)
		let labels = frames.byID.filter { $0.key.hasPrefix("age.") }.map { (age: String($0.key.dropFirst(4)), width: $0.value.width) }
			.sorted { Int($0.age)! < Int($1.age)! }
		#expect(labels.map(\.age) == stride(from: 45, through: 85, by: 5).map(String.init), "at \(Int(width)) pt: \(labels.map(\.age))")
		let band = plot.width / CGFloat(ages.count)
		func center(_ age: String) -> CGFloat { plot.minX + (CGFloat(ages.firstIndex(of: age)!) + 0.5) * band }
		for (left, right) in zip(labels, labels.dropFirst()) {
			let gap = center(right.age) - center(left.age) - (left.width + right.width) / 2
			#expect(gap >= 8, "\(left.age) and \(right.age) are \(gap) pt apart at \(Int(width)) pt")
		}
	}
}
