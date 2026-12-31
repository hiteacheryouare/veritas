import AppKit
import Charts
import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// What each category on a chart's x axis stands for, which decides where its labels may land.
enum AxisRhythm: Equatable {
	/// A month each. Labels land every 1, 2, 3, 6, 12, 24, 60 or 120 months, counted from January.
	case months([Month])
	/// A quarter each, by its first month, on the same round months.
	case quarters([Month])
	/// Weeks, days and years: every 1, 2, 5, 10, 20, 50 and so on, counted from the first label that
	/// fits inside the plot.
	case plain

	init(_ months: [Month?]) {
		let known = months.compactMap { $0 }
		self = known.count == months.count ? .months(known) : .plain
	}

	/// A custom report's intervals, `2026-06` for a month or a quarter's first month.
	init(unit: ReportIntervalUnit, intervals: [String]) {
		let months = intervals.map { $0.split(separator: "-").count == 2 ? Month(date: $0) : nil }
		switch (unit, AxisRhythm(months)) {
		case (.monthly, .months(let known)): self = .months(known)
		case (.quarterly, .months(let known)): self = .quarters(known)
		default: self = .plain
		}
	}

	fileprivate func steps(_ count: Int) -> [Int] {
		switch self {
		case .months: return [1, 2, 3, 6, 12, 24, 60, 120]
		case .quarters: return [3, 6, 12, 24, 60, 120]
		case .plain:
			var steps: [Int] = []
			var scale = 1
			while (steps.last ?? 0) < count {
				steps += [scale, 2 * scale, 5 * scale]
				scale *= 10
			}
			return steps
		}
	}

	fileprivate func landings(_ step: Int, from first: Int, count: Int) -> [Int] {
		switch self {
		case .months(let months), .quarters(let months):
			months.indices.filter { (Int(months[$0].year) * 12 + Int(months[$0].month) - 1) % step == 0 }
		case .plain:
			Array(stride(from: first, to: count, by: step))
		}
	}
}

/// Which labels a category axis draws: at most 12 short ones such as "Jun" or six longer ones, and
/// once the plot's width is known, every label inside the plot and at least 8 pt from the next.
/// Each category is an equal band of the plot with its label centred under it. When no step's
/// labels fit, the one nearest the middle does alone.
enum AxisLabelPlan {
	static let gap: CGFloat = 8

	static func shown(_ headings: [String], widths: [CGFloat], rhythm: AxisRhythm, plot: CGFloat?, yearless: Bool = false) -> [Int] {
		let count = headings.count
		guard count > 0, widths.count == count else { return [] }
		let most = yearless || headings.allSatisfy { $0.count <= 4 } ? 12 : 6
		let band = (plot ?? 0) / CGFloat(count)
		func center(_ index: Int) -> CGFloat { (CGFloat(index) + 0.5) * band }
		func inside(_ index: Int) -> Bool {
			guard let plot else { return true }
			return center(index) - widths[index] / 2 >= 0 && center(index) + widths[index] / 2 <= plot
		}
		func spaced(_ picks: [Int]) -> Bool {
			guard plot != nil else { return true }
			return zip(picks, picks.dropFirst()).allSatisfy { left, right in
				center(right) - center(left) - (widths[left] + widths[right]) / 2 >= gap
			}
		}
		let fitting = (0..<count).filter(inside)
		guard let first = fitting.first else { return [] }
		for step in rhythm.steps(count) {
			let picks = rhythm.landings(step, from: first, count: count).filter(inside)
			if !picks.isEmpty, picks.count <= most, spaced(picks) { return picks }
		}
		let middle = CGFloat(count) / 2
		return [fitting.min { abs(CGFloat($0) + 0.5 - middle) < abs(CGFloat($1) + 0.5 - middle) } ?? first]
	}

	/// The most days between two labels without the year: six months, so "Jan, Jul" still reads
	/// right and "Apr 7, Mar 23" a year apart never shows.
	static let yearlessDays = 184

	/// The labels to draw and their text: each heading with its year, unless fewer than two fit with
	/// it and two or more fit as `yearless` gives them ("Jul", "Dec 15", "Q1"), each starting within
	/// `yearlessDays` of the next by `starts`.
	static func labels(
		_ headings: [String], yearless: [String], starts: [Date?], rhythm: AxisRhythm, plot: CGFloat?, width: (String) -> CGFloat
	) -> [(index: Int, text: String)] {
		let picks = shown(headings, widths: headings.map(width), rhythm: rhythm, plot: plot)
		let withYear = picks.map { (index: $0, text: headings[$0]) }
		guard picks.count < 2, headings.count > 1, yearless.count == headings.count, starts.count == headings.count, yearless != headings else {
			return withYear
		}
		let short = shown(yearless, widths: yearless.map(width), rhythm: rhythm, plot: plot, yearless: true)
		let close = zip(short, short.dropFirst()).allSatisfy { left, right in
			guard let from = starts[left], let to = starts[right] else { return false }
			return (to.timeIntervalSince(from) / 86_400).rounded() <= Double(yearlessDays)
		}
		return short.count >= 2 && close ? short.map { (index: $0, text: yearless[$0]) } : withYear
	}

	/// When each period starts, from keys such as `2026-06-15` or `2026-06`.
	static func starts(_ keys: [String]) -> [Date?] {
		keys.map { CivilDate.date($0) ?? Month(date: $0)?.date() }
	}
}

/// The width SwiftUI gives a label, measured the way `CardChartRoom.entryWidth` measures a name.
enum AxisLabelWidth {
	static func caption(_ text: String) -> CGFloat {
		measure(text, NSFont.systemFont(ofSize: TextSize.caption.rawValue))
	}

	/// `.figures(.caption, weight:)`: rounded, with tabular digits.
	static func figures(_ text: String, weight: NSFont.Weight) -> CGFloat {
		let digits = NSFont.monospacedDigitSystemFont(ofSize: TextSize.caption.rawValue, weight: weight)
		let font = digits.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: TextSize.caption.rawValue) } ?? digits
		return measure(text, font)
	}

	private static func measure(_ text: String, _ font: NSFont) -> CGFloat {
		ceil((text as NSString).size(withAttributes: [.font: font]).width) + 1
	}
}

/// A category axis of months, quarters, weeks, days or years. Charts marks every category whatever
/// values it's given, so a heading without a label draws nothing. The values keep the year when a
/// label leaves it off, so two Januaries stay apart and VoiceOver reads the whole date.
@MainActor func monthAxis(
	_ headings: [String], yearless: [String], starts: [Date?], rhythm: AxisRhythm, plot: CGFloat?
) -> some AxisContent {
	let drawn = Dictionary(
		AxisLabelPlan.labels(headings, yearless: yearless, starts: starts, rhythm: rhythm, plot: plot, width: AxisLabelWidth.caption)
			.map { (headings[$0.index], $0.text) },
		uniquingKeysWith: { first, _ in first }
	)
	return AxisMarks(values: headings) { value in
		if let heading = value.as(String.self), let text = drawn[heading] {
			AxisValueLabel {
				Text(text).font(.text(.caption)).foregroundStyle(.textTertiary).fixedSize()
					.accessibilityLabel(heading)
			}
		}
	}
}

extension View {
	/// Keeps the plot's width in `width`, for an axis that fits its labels to it.
	func plotWidth(_ width: Binding<CGFloat?>, reportedAs id: String) -> some View {
		chartPlotStyle { plot in
			plot.reportsFrame(id)
				.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width.wrappedValue = $0 }
		}
	}
}
