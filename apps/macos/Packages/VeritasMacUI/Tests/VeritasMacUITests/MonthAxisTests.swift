import AppKit
import Charts
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// Month headings with a year are labelled every second, fifth or tenth month, so the labels stay apart.
@MainActor
@Suite(.serialized, .processGlobals)
struct MonthAxisTests {
	@MainActor final class Frames {
		var byID: [String: CGRect] = [:]
	}

	@Test(arguments: [(12, true), (24, false), (24, true), (60, false), (60, true)])
	func monthLabelsStayApart(months count: Int, atTheNarrowestPage narrow: Bool) throws {
		let width = narrow ? PageMinimumWidthTests.available - 2 * Spacing.s5 : 900
		let names = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
		let headings: [String] = (0..<count).map { (i: Int) -> String in names[(i + 6) % 12] + " " + String(2025 + (i + 6) / 12) }
		let every = count <= 12 ? 2 : count <= 30 ? 5 : 10
		let values: [Double] = (0..<count).map { Double($0) * 1_000_000 }
		let frames = Frames()
		let chart = Card {
			Chart(0..<count, id: \.self) { (index: Int) in
				LineMark(x: .value("Month", headings[index]), y: .value("Net worth", values[index]))
			}
			.chartXAxis { monthAxis(headings) }
			.chartYAxis { moneyAxis(MoneyFormat()) }
			.chartPlotStyle { $0.reportsFrame("plot") }
			.frame(height: 220)
		}
		.frame(width: width)
		.environment(\.frameReported) { id, rect in frames.byID[id] = rect }
		let host = NSHostingView(rootView: chart.background(.surfaceWindow))
		host.frame.size = CGSize(width: width, height: 300)
		let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.contentView = host
		defer { window.close() }
		host.layoutSubtreeIfNeeded()
		RunLoop.main.run(until: .now.addingTimeInterval(0.6))
		host.layoutSubtreeIfNeeded()

		let plot = try #require(frames.byID["plot"], "the plot reported its frame")
		let labels = frames.byID.filter { $0.key.hasPrefix("month.") }.map { (heading: String($0.key.dropFirst(6)), width: $0.value.width) }
			.sorted { headings.firstIndex(of: $0.heading)! < headings.firstIndex(of: $1.heading)! }
		#expect(labels.map(\.heading) == stride(from: 0, to: count, by: every).map { headings[$0] }, "\(count) months at \(Int(width)) pt: \(labels.map(\.heading))")
		let band = plot.width / CGFloat(count)
		func center(_ heading: String) -> CGFloat { plot.minX + (CGFloat(headings.firstIndex(of: heading)!) + 0.5) * band }
		for (left, right) in zip(labels, labels.dropFirst()) {
			let gap = center(right.heading) - center(left.heading) - (left.width + right.width) / 2
			#expect(gap >= 8, "\(left.heading) and \(right.heading) are \(gap) pt apart, \(count) months at \(Int(width)) pt")
		}
	}
}
