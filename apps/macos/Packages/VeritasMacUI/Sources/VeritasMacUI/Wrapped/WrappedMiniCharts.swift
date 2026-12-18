import Accessibility
import SwiftUI
import VeritasDesign
import VeritasKit

/// A Gregorian calendar in the user's language, so month initials read as
/// they do elsewhere in the app. A bare calendar has no locale and prints "M01".
private let localGregorian: Calendar = {
	var calendar = Calendar(identifier: .gregorian)
	calendar.locale = .current
	return calendar
}()

private let monthInitials = localGregorian.veryShortStandaloneMonthSymbols

/// The chart for a moment, drawn from the core's own shares and series. Every
/// size comes from the width it is given, so a story screen and a card use the same drawing.
struct WrappedChartView: View {
	let chart: WrappedMoment.Chart
	let spoken: String?
	let theme: WrappedTheme

	var body: some View {
		Group {
			switch chart {
			case .proportion(let segments): WrappedProportion(segments: segments, theme: theme)
			case .ranking(let rows): WrappedRanking(rows: rows, theme: theme)
			case .months(let columns, let reference): WrappedMonths(columns: columns, reference: reference, spoken: spoken ?? "", theme: theme)
			case .line(let points, let title): WrappedLine(points: points, title: title, spoken: spoken ?? "", theme: theme)
			case .calendar(let calendar, let spoken): WrappedYearCalendar(calendar: calendar, spoken: spoken, theme: theme)
			case .timeline(let milestones): WrappedTimeline(milestones: milestones, theme: theme)
			}
		}
		.accessibilityIdentifier(identifier)
	}

	private var identifier: String {
		if case .calendar = chart { "wrapped.calendar" } else { "wrapped.chart" }
	}
}

/// Spent against left over, one bar split by the core's tenths.
private struct WrappedProportion: View {
	let segments: [WrappedMoment.Segment]
	let theme: WrappedTheme

	var body: some View {
		VStack(alignment: .leading, spacing: 10) {
			GeometryReader { proxy in
				let total = CGFloat(max(segments.map(\.share).reduce(0, +), 1))
				HStack(spacing: 3) {
					ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
						RoundedRectangle(cornerRadius: 6)
							.fill(index == 0 ? theme.mark : theme.markSoft)
							.frame(width: max(0, (proxy.size.width - 3 * CGFloat(segments.count - 1)) * CGFloat(segment.share) / total))
					}
				}
			}
			.frame(height: 40)
			HStack {
				ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
					Text(segment.label)
						.font(WrappedType.chart())
						.foregroundStyle(theme.ink)
					if index < segments.count - 1 { Spacer() }
				}
			}
		}
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(segments.map(\.label).joined(separator: ", "))
	}
}

/// A ranked list: a name, a bar by the core's share, and its figure.
private struct WrappedRanking: View {
	let rows: [WrappedMoment.Row]
	let theme: WrappedTheme

	var body: some View {
		let longest = CGFloat(max(rows.compactMap(\.share).max() ?? 0, 1))
		VStack(alignment: .leading, spacing: 10) {
			ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
				HStack(spacing: 12) {
					Text(row.label)
						.font(WrappedType.detail(14))
						.foregroundStyle(theme.ink)
						.lineLimit(1)
						.frame(width: 120, alignment: .leading)
					GeometryReader { proxy in
						if let share = row.share, share > 0 {
							Capsule()
								.fill(index == 0 ? theme.accent : theme.markSoft)
								.frame(width: max(4, proxy.size.width * CGFloat(share) / longest))
						}
					}
					.frame(height: 10)
					Text(row.value)
						.font(WrappedType.chart(14))
						.foregroundStyle(theme.ink)
						.lineLimit(1)
						.frame(minWidth: 64, alignment: .trailing)
				}
			}
		}
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(rows.map { [$0.label, $0.value, $0.note].compactMap(\.self).joined(separator: ", ") }.joined(separator: ". "))
	}
}

/// A column per month by the core's share of total out: the biggest month in
/// the accent, a refund month hatched below the line, "n/a" where the core
/// gave no share, and the typical month as a dashed line.
private struct WrappedMonths: View {
	let columns: [WrappedMoment.Column]
	let reference: WrappedMoment.Reference?
	let spoken: String
	let theme: WrappedTheme

	private let gap: CGFloat = 6
	private let axis: CGFloat = 20

	var body: some View {
		GeometryReader { proxy in
			let width = (proxy.size.width - gap * 11) / 12
			let shares = columns.compactMap(\.share)
			let up = CGFloat(max(shares.max() ?? 0, reference?.share ?? 0, 0))
			let down = CGFloat(max(-(shares.min() ?? 0), 0))
			let plot = proxy.size.height - axis
			let scale = up + down > 0 ? plot / (up + down) : 0
			let baseline = up * scale
			let x = { (slot: Int) in CGFloat(slot) * (width + gap) }
			ZStack(alignment: .topLeading) {
				Rectangle().fill(theme.markSoft).frame(width: proxy.size.width, height: 1).offset(y: baseline)
				if let reference {
					let y = baseline - CGFloat(reference.share) * scale
					Path { path in
						path.move(to: CGPoint(x: 0, y: y))
						path.addLine(to: CGPoint(x: proxy.size.width, y: y))
					}
					.stroke(theme.mark, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
				}
				ForEach(Array(columns.enumerated()), id: \.element.id) { index, column in
					mark(column, width: width, baseline: baseline, scale: scale)
						.offset(x: x(column.slot))
						.staged(2 + index)
				}
				ForEach(0..<12, id: \.self) { slot in
					Text(monthInitials[slot])
						.font(WrappedType.chart(11))
						.foregroundStyle(theme.ink.opacity(columns.contains { $0.slot == slot } ? 1 : 0.5))
						.frame(width: width)
						.offset(x: x(slot), y: proxy.size.height - axis + 6)
				}
			}
		}
		.frame(height: 150)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(spoken)
		.accessibilityChartDescriptor(WrappedMonthsDescriptor(columns: columns))
	}

	@ViewBuilder private func mark(_ column: WrappedMoment.Column, width: CGFloat, baseline: CGFloat, scale: CGFloat) -> some View {
		if let share = column.share {
			let height = max(CGFloat(abs(share)) * scale, share == 0 ? 0 : 2)
			Group {
				if column.isRefund {
					WrappedHatch(color: theme.mark).overlay(Rectangle().strokeBorder(theme.mark, lineWidth: 1))
				} else {
					Rectangle().fill(column.isBiggest ? theme.accent : theme.markSoft)
				}
			}
			.frame(width: width, height: height)
			.offset(y: share >= 0 ? baseline - height : baseline)
		} else {
			Text(WrappedWords.notApplicable)
				.font(WrappedType.chart(10))
				.foregroundStyle(theme.ink)
				.frame(width: width)
				.offset(y: baseline - 14)
		}
	}
}

/// Net worth at each month end: a line through the core's month ends, the last one marked.
private struct WrappedLine: View {
	let points: [WrappedMoment.Point]
	let title: String
	let spoken: String
	let theme: WrappedTheme

	private let axis: CGFloat = 20

	var body: some View {
		GeometryReader { proxy in
			let values = points.map { CGFloat($0.value) }
			let low = values.min() ?? 0, high = values.max() ?? 0
			let plot = proxy.size.height - axis - 16
			let point = { (item: WrappedMoment.Point) -> CGPoint in
				let x = proxy.size.width * CGFloat(item.slot) / 11
				let y = 8 + (high > low ? (high - CGFloat(item.value)) / (high - low) * plot : plot / 2)
				return CGPoint(x: x, y: y)
			}
			ZStack(alignment: .topLeading) {
				Path { path in
					for (index, item) in points.enumerated() {
						if index == 0 { path.move(to: point(item)) } else { path.addLine(to: point(item)) }
					}
				}
				.stroke(theme.mark, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
				.staged(2)
				if let last = points.last {
					Circle().fill(theme.accent).frame(width: 12, height: 12).position(point(last)).staged(4)
				}
				ForEach(0..<12, id: \.self) { slot in
					Text(monthInitials[slot])
						.font(WrappedType.chart(11))
						.foregroundStyle(theme.ink.opacity(points.contains { $0.slot == slot } ? 1 : 0.5))
						.position(x: proxy.size.width * CGFloat(slot) / 11, y: proxy.size.height - axis / 2)
				}
			}
		}
		.frame(height: 150)
		.padding(.horizontal, 6)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(spoken)
		.accessibilityChartDescriptor(WrappedLineDescriptor(points: points, title: title))
	}
}

/// The year as twelve small month grids: a no-spend day in the accent, a day
/// spent in a soft tint, and a day outside the evaluated range left as an outline (FC-8 N3).
private struct WrappedYearCalendar: View {
	let calendar: WrappedMoment.Calendar
	let spoken: String
	let theme: WrappedTheme
	@AppStorage(DatePreferences.weekStartKey, store: AppPreferences.store) private var weekStart = DatePreferences.WeekStart.system

	private let gap: CGFloat = 14
	private let spacing: CGFloat = 2
	private let rowGap: CGFloat = 10

	var body: some View {
		GeometryReader { proxy in
			let month = (proxy.size.width - gap * 3) / 4
			let widthCell = (month - spacing * 6) / 7
			let heightCell = ((proxy.size.height - rowGap * 2) / 3 - spacing * 5) / 6
			let cell = max(3, min(widthCell, heightCell))
			Grid(horizontalSpacing: gap, verticalSpacing: rowGap) {
				ForEach(0..<3, id: \.self) { row in
					GridRow {
						ForEach(0..<4, id: \.self) { column in
							grid(row * 4 + column + 1, cell: cell)
						}
					}
				}
			}
		}
		.frame(minHeight: 60)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(([spoken] + calendar.months).joined(separator: ". "))
		.staged(2)
	}

	private func grid(_ month: Int, cell: CGFloat) -> some View {
		let year = Int(calendar.year)
		let first = DateComponents(calendar: localGregorian, year: year, month: month, day: 1).date ?? .distantPast
		let days = localGregorian.range(of: .day, in: .month, for: first)?.count ?? 30
		let lead = (localGregorian.component(.weekday, from: first) - weekStart.firstWeekday(system: localGregorian.firstWeekday) + 7) % 7
		return LazyVGrid(columns: Array(repeating: GridItem(.fixed(cell), spacing: spacing), count: 7), alignment: .leading, spacing: spacing) {
			ForEach(0..<(lead + days), id: \.self) { index in
				if index < lead {
					Color.clear.frame(width: cell, height: cell)
				} else {
					day(String(format: "%04d-%02d-%02d", year, month, index - lead + 1), cell: cell)
				}
			}
		}
		.frame(width: cell * 7 + spacing * 6, alignment: .topLeading)
	}

	@ViewBuilder private func day(_ date: String, cell: CGFloat) -> some View {
		let evaluated = calendar.first.map { $0 <= date } == true && calendar.last.map { date <= $0 } == true
		if calendar.dates.contains(date) {
			RoundedRectangle(cornerRadius: 1.5).fill(theme.accent).frame(width: cell, height: cell)
		} else if evaluated {
			RoundedRectangle(cornerRadius: 1.5).fill(theme.track).frame(width: cell, height: cell)
		} else {
			RoundedRectangle(cornerRadius: 1.5).strokeBorder(theme.track, lineWidth: 0.5).frame(width: cell, height: cell)
		}
	}
}

/// Twelve months along a line with a dot in each month a goal was reached.
private struct WrappedTimeline: View {
	let milestones: [WrappedMoment.Milestone]
	let theme: WrappedTheme

	var body: some View {
		GeometryReader { proxy in
			let step = proxy.size.width / 12
			ZStack(alignment: .topLeading) {
				Capsule().fill(theme.track).frame(width: proxy.size.width, height: 4).offset(y: 18)
				ForEach(Array(milestones.enumerated()), id: \.element.id) { index, milestone in
					Circle()
						.fill(theme.accent)
						.overlay(Circle().strokeBorder(theme.ink, lineWidth: 2))
						.frame(width: 20, height: 20)
						.offset(x: step * (CGFloat(milestone.slot) + 0.5) - 10, y: 10)
						.staged(2 + index)
				}
				ForEach(0..<12, id: \.self) { slot in
					Text(monthInitials[slot])
						.font(WrappedType.chart(11))
						.foregroundStyle(theme.ink.opacity(milestones.contains { $0.slot == slot } ? 1 : 0.6))
						.frame(width: step)
						.offset(x: step * CGFloat(slot), y: 40)
				}
			}
		}
		.frame(height: 62)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(milestones.map { "\($0.label), \($0.monthName)" }.joined(separator: "; "))
	}
}

/// Diagonal hatching, the refund month's non-color signal.
private struct WrappedHatch: View {
	let color: Color

	var body: some View {
		Canvas { context, size in
			var stripes = Path()
			var x = -size.height
			while x < size.width {
				stripes.move(to: CGPoint(x: x, y: size.height))
				stripes.addLine(to: CGPoint(x: x + size.height, y: 0))
				x += 5
			}
			context.stroke(stripes, with: .color(color), lineWidth: 1)
		}
		.clipped()
	}
}

/// The column chart as an audio graph: each month and its share of total out.
private struct WrappedMonthsDescriptor: AXChartDescriptorRepresentable {
	let columns: [WrappedMoment.Column]

	func makeChartDescriptor() -> AXChartDescriptor {
		let drawn = columns.filter { $0.share != nil }
		let values = drawn.compactMap(\.share).map { Double($0) / 10 }
		let x = AXCategoricalDataAxisDescriptor(title: "Month", categoryOrder: drawn.map(\.name))
		let y = AXNumericDataAxisDescriptor(title: "Share of total out", range: (min(values.min() ?? 0, 0))...(max(values.max() ?? 0, 1)), gridlinePositions: []) { "\($0.formatted(.number.precision(.fractionLength(1))))%" }
		let series = AXDataSeriesDescriptor(name: "Spending", isContinuous: false, dataPoints: zip(drawn, values).map { AXDataPoint(x: $0.name, y: $1) })
		return AXChartDescriptor(title: "Spending by month", summary: nil, xAxis: x, yAxis: y, additionalAxes: [], series: [series])
	}
}

/// The net worth line as an audio graph.
private struct WrappedLineDescriptor: AXChartDescriptorRepresentable {
	let points: [WrappedMoment.Point]
	let title: String

	func makeChartDescriptor() -> AXChartDescriptor {
		let values = points.map { Double($0.value) }
		let x = AXCategoricalDataAxisDescriptor(title: "Month", categoryOrder: points.map(\.name))
		let y = AXNumericDataAxisDescriptor(title: title, range: (values.min() ?? 0)...(max(values.max() ?? 0, (values.min() ?? 0) + 1)), gridlinePositions: []) { _ in "" }
		let series = AXDataSeriesDescriptor(name: title, isContinuous: true, dataPoints: zip(points, points.map(\.spoken)).map { AXDataPoint(x: $0.name, y: Double($0.value), label: $1) })
		return AXChartDescriptor(title: "\(title) at each month end", summary: nil, xAxis: x, yAxis: y, additionalAxes: [], series: [series])
	}
}

extension EnvironmentValues {
	/// The moment is being seen for the first time this session, so its chart
	/// marks arrive in order within the `stage` budget.
	@Entry var wrappedEntrance = false
}

extension View {
	/// One part of a moment's first-view entrance, `step` staggers in.
	func staged(_ step: Int) -> some View {
		modifier(Staged(step: step))
	}
}

private struct Staged: ViewModifier {
	let step: Int
	@Environment(\.wrappedEntrance) private var entrance
	@State private var isIn: Bool?

	func body(content: Content) -> some View {
		content
			.shown(isIn ?? !entrance, .staged(step))
			.onAppear { isIn = true }
	}
}
