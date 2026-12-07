import SwiftUI

/// The one place a chart gets a color. Every chart in Veritas, and Wrapped's
/// mini charts, asks this and never picks a color of its own.
///
/// Series are the six categorical slots (design/tokens.md, Chart palette), in a
/// fixed order that is part of their validation: raspberry, sky, copper, aqua,
/// cobalt, lime. A series takes the slot of its index and keeps it, so a filter
/// never repaints the series that remain. Past the sixth, a series is `other`,
/// the same graphite as spending, and the chart's legend and labels name it.
///
/// Money keeps its own colors in a chart: income, spending, savings and debt
/// paydown are the `ColorToken.chart*` and `money*` tokens, not series.
public enum ChartPalette {
	public static let series: [ColorToken] = [.chartSeries1, .chartSeries2, .chartSeries3, .chartSeries4, .chartSeries5, .chartSeries6]

	public static let other = ColorToken.chartExpense

	/// What a series at `index` (zero-based) is drawn in.
	public static func series(_ index: Int) -> ColorToken {
		series.indices.contains(index) ? series[index] : other
	}

	/// A what-if line: index 0 is the baseline's ink, then the compared what-ifs take the series in order.
	public static func scenario(_ index: Int) -> ColorToken {
		index == 0 ? .chartBaseline : series(index - 1)
	}
}

public extension Color {
	/// A series' fill, for marks that take a stroke or no contrast edge: bars, areas, legend dots.
	static func chartSeries(_ index: Int) -> Color { Color(ChartPalette.series(index)) }

	/// A series for Swift Charts and lines, which can't take a stroke.
	static func chartSeriesMark(_ index: Int) -> Color { .chartMark(ChartPalette.series(index)) }

	static func chartScenario(_ index: Int) -> Color { Color(ChartPalette.scenario(index)) }
}
