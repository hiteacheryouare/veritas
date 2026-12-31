import AppKit
import Charts
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// The picture check finds what it's meant to: a chart that draws the plan's labels passes, and one
/// that draws them a category off, leaves one out, runs one past the plot's edge or draws none fails,
/// on a screen of one pixel to a point, as CI's is, and of two.
@MainActor
@Suite(.serialized, .processGlobals)
struct AxisInkTests {
	private struct Probe: View {
		let headings: [String]
		let shown: Set<Int>
		@State private var plot: CGFloat?

		var body: some View {
			Chart(headings.indices, id: \.self) { index in
				LineMark(x: .value("Day", headings[index]), y: .value("Amount", Double(index % 5)))
			}
			.chartXAxis {
				AxisMarks(values: headings) { value in
					if let heading = value.as(String.self), let index = headings.firstIndex(of: heading), shown.contains(index) {
						AxisValueLabel { MonthAxisTests.caption(heading) }
					}
				}
			}
			.chartYAxis(.hidden)
			.plotWidth($plot, reportedAs: "probe.plot")
		}
	}

	private let headings = ReportPeriod.intervals(MonthAxisTests.dayKeys(from: "2025-12-10", count: 31, every: 1), unit: .daily)
	private let size = CGSize(width: 460, height: 200)

	private func faults(at scale: CGFloat, drawing shown: (_ picks: [Int]) -> [Int]) async throws -> (picks: [Int], faults: [String]) {
		let widths = headings.map(AxisLabelWidth.caption)
		let measured = try #require(try await MonthAxisTests.draw(Probe(headings: headings, shown: []), size: size, until: "probe.plot").all["probe.plot"])
		let picks = AxisLabelPlan.shown(headings, widths: widths, rhythm: .plain, plot: measured.width)
		let frames = try await MonthAxisTests.draw(Probe(headings: headings, shown: Set(shown(picks))), size: size, until: "probe.plot", scale: scale)
		let plot = try #require(frames.all["probe.plot"])
		#expect(plot.width == measured.width, "the labels drawn don't change the plot's width")
		let labels = picks.map { AxisInk.Label(index: $0, width: widths[$0], lines: [MonthAxisTests.caption(headings[$0])]) }
		return (picks, try #require(frames.picture).faults(plot: plot, count: headings.count, labels: labels))
	}

	@Test(arguments: [1, 2] as [CGFloat])
	func theLabelsThePlanPicksPass(scale: CGFloat) async throws {
		let (picks, faults) = try await faults(at: scale) { $0 }
		#expect(picks.count >= 2 && picks.first != 0, "the plan leaves the first day out and labels more than one: \(picks)")
		#expect(faults.isEmpty, "\(faults)")
	}

	@Test(arguments: [1, 2] as [CGFloat])
	func labelsACategoryOffFail(scale: CGFloat) async throws {
		let (_, faults) = try await faults(at: scale) { $0.map { $0 + 1 } }
		#expect(faults.contains { $0.hasPrefix("label") && $0.contains("expected") }, "\(faults)")
	}

	@Test(arguments: [1, 2] as [CGFloat])
	func aLabelLeftOutFails(scale: CGFloat) async throws {
		let (_, faults) = try await faults(at: scale) { Array($0.dropLast()) }
		#expect(faults.contains { $0.contains("nothing drawn") }, "\(faults)")
	}

	/// The last day's label, because the first's is all but covered by the next one the plan picks.
	@Test(arguments: [1, 2] as [CGFloat])
	func aLabelPastThePlotsEdgeFails(scale: CGFloat) async throws {
		let last = headings.count - 1
		let (picks, faults) = try await faults(at: scale) { $0 + [last] }
		#expect(AxisLabelPlan.shown(headings, widths: headings.map(AxisLabelWidth.caption), rhythm: .plain, plot: nil).contains(last))
		#expect(!picks.contains(last), "the last day's label doesn't fit inside the plot")
		#expect(faults.count == 1 && faults[0].contains("no label explains"), "\(faults)")
	}

	@Test(arguments: [1, 2] as [CGFloat])
	func anEmptyAxisFails(scale: CGFloat) async throws {
		let (_, faults) = try await faults(at: scale) { _ in [] }
		#expect(faults == ["line 1: no ink under the plot"], "\(faults)")
		let none = AxisInk(try AxisInk.picture(NSView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))), width: 10)
		#expect(try none.faults(plot: CGRect(x: 0, y: 0, width: 10, height: 5), count: 1, labels: []) == ["the plan picks no label"])
	}
}
