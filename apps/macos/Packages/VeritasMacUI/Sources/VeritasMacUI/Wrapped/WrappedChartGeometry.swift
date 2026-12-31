import CoreGraphics
import VeritasDesign
import VeritasKit

/// Where the wall puts its tiles. A tile keeps its shape at 1280 (270 by 230)
/// and grows with the window, so the wall's edges stay on the story's margins.
struct WrappedWallGeometry: Equatable {
	static let columns = 4
	static let top = Spacing.s8 + Spacing.s5
	static let bottom = Spacing.s8 + Spacing.s6
	static let titleHeight: CGFloat = 40
	private static let shape = CGSize(width: 270, height: 230)
	private static let largest: CGFloat = 1.5

	let tile: CGSize
	let rows: Int

	var width: CGFloat { tile.width * CGFloat(Self.columns) + WrappedGrid.gutter * CGFloat(Self.columns - 1) }

	init(window: CGSize, tiles: Int) {
		rows = max((tiles + Self.columns - 1) / Self.columns, 1)
		let across = window.width - WrappedGrid.margin * 2 - WrappedGrid.gutter * CGFloat(Self.columns - 1)
		let down = window.height - Self.top - Self.bottom - Self.titleHeight - WrappedGrid.gutter * CGFloat(rows)
		let width = min(max(across / CGFloat(Self.columns), 0), Self.shape.width * Self.largest)
		tile = CGSize(width: width, height: min(max(down / CGFloat(rows), 0), width * Self.shape.height / Self.shape.width))
	}
}

/// A tile's text takes the same room whatever it says, so the lines and the
/// charts of a row start level, and the chart gets everything under them.
struct WrappedTileLayout: Equatable {
	static let line = CGFloat(32)

	let padding: CGFloat
	let figure: TextSize
	let figureHeight: CGFloat
	let chart: CGSize

	init(tile: CGSize) {
		let isShort = tile.height < 200
		padding = isShort ? Spacing.s3 : Spacing.s4
		figure = isShort ? .title : .headline
		figureHeight = isShort ? 24 : 34
		let text = figureHeight + Spacing.s0 + Self.line + (isShort ? Spacing.s2 : Spacing.s3)
		chart = CGSize(width: max(tile.width - padding * 2, 0), height: max(tile.height - padding * 2 - text, 0))
	}
}

/// Month initials go under a chart that is tall enough to give up the room.
private let axisHeight: CGFloat = 20
private let axisMinimum: CGFloat = 60

struct WrappedMonthsGeometry {
	let size: CGSize
	let gap: CGFloat
	let column: CGFloat
	let showsInitials: Bool
	let baseline: CGFloat
	private let plot: CGFloat
	private let scale: CGFloat

	init(size: CGSize, columns: [WrappedMoment.Column], reference: WrappedMoment.Reference?) {
		self.size = size
		gap = size.width < 200 ? 3 : 6
		column = max((size.width - gap * 11) / 12, 0)
		showsInitials = size.height >= axisMinimum && column >= 10
		let shares = columns.compactMap(\.share)
		let up = CGFloat(max(shares.max() ?? 0, reference?.share ?? 0, 0))
		let down = CGFloat(max(-(shares.min() ?? 0), 0))
		plot = max(size.height - (showsInitials ? axisHeight : 0), 0)
		scale = up + down > 0 ? plot / (up + down) : 0
		baseline = up * scale
	}

	func x(_ slot: Int) -> CGFloat { CGFloat(slot) * (column + gap) }

	func y(_ share: Int64) -> CGFloat { baseline - CGFloat(share) * scale }

	/// A month's column, at least 2 tall so a small one still shows.
	func bar(_ slot: Int, share: Int64) -> CGRect {
		let height = share == 0 ? 0 : max(CGFloat(abs(share)) * scale, 2)
		let top = share >= 0 ? baseline - height : baseline
		return CGRect(x: x(slot), y: min(max(top, 0), max(plot - height, 0)), width: column, height: height)
	}
}

struct WrappedLineGeometry {
	static let mark: CGFloat = 12
	static let stroke: CGFloat = 3
	private static let inset: CGFloat = 8

	let size: CGSize
	let showsInitials: Bool
	private let low: CGFloat
	private let high: CGFloat

	init(size: CGSize, points: [WrappedMoment.Point]) {
		self.size = size
		showsInitials = size.height >= axisMinimum
		let values = points.map { CGFloat($0.value) }
		low = values.min() ?? 0
		high = values.max() ?? 0
	}

	func x(_ slot: Int) -> CGFloat {
		Self.mark / 2 + (size.width - Self.mark) * CGFloat(slot) / 11
	}

	func point(_ point: WrappedMoment.Point) -> CGPoint {
		let plot = max(size.height - (showsInitials ? axisHeight : 0) - Self.inset * 2, 0)
		return CGPoint(x: x(point.slot), y: Self.inset + (high > low ? (high - CGFloat(point.value)) / (high - low) * plot : plot / 2))
	}

	var initialsY: CGFloat { size.height - axisHeight / 2 }
}

/// Twelve small months, four across. A tile has less room, so its gaps close
/// up, it may go six across, and its months spread to both edges.
struct WrappedCalendarGeometry: Equatable {
	let across: Int
	let cell: CGFloat
	let spacing: CGFloat
	let gap: CGFloat
	let rowGap: CGFloat

	var rows: Int { 12 / across }
	var month: CGSize { CGSize(width: cell * 7 + spacing * 6, height: cell * 6 + spacing * 5) }
	var size: CGSize {
		CGSize(width: month.width * CGFloat(across) + gap * CGFloat(across - 1), height: month.height * CGFloat(rows) + rowGap * CGFloat(rows - 1))
	}

	private init(_ size: CGSize, across: Int, spacing: CGFloat, gap: CGFloat, rowGap: CGFloat) {
		let rows = CGFloat(12 / across), columns = CGFloat(across)
		let wide = ((size.width - gap * (columns - 1)) / columns - spacing * 6) / 7
		let tall = ((size.height - rowGap * (rows - 1)) / rows - spacing * 5) / 6
		self.across = across
		self.spacing = spacing
		self.gap = gap
		self.rowGap = rowGap
		cell = min(wide, tall)
	}

	private init(_ other: Self, gap: CGFloat) {
		across = other.across
		cell = other.cell
		spacing = other.spacing
		rowGap = other.rowGap
		self.gap = gap
	}

	static func story(_ size: CGSize) -> Self {
		Self(size, across: 4, spacing: 2, gap: 14, rowGap: 10)
	}

	static func tile(_ size: CGSize) -> Self {
		let fits = [4, 6].map { Self(size, across: $0, spacing: size.height < 60 ? 0.5 : 1, gap: 6, rowGap: size.height < 60 ? 4 : 8) }
		let best = fits.max { $0.cell < $1.cell } ?? story(size)
		return Self(best, gap: (size.width - best.month.width * CGFloat(best.across)) / CGFloat(best.across - 1))
	}
}

/// How many of a ranking's rows a tile holds. A short tile closes the rows up
/// to keep two named, and only when two still don't fit do the bars go alone.
struct WrappedTileRankingLayout: Equatable {
	static let text: CGFloat = 14

	let rows: Int
	let showsText: Bool
	let bar: CGFloat
	let lead: CGFloat

	var rowHeight: CGFloat { showsText ? Self.text + lead + bar : bar }
	var gap: CGFloat { showsText ? Spacing.s2 : Spacing.s1 }
	var height: CGFloat { rowHeight * CGFloat(rows) + gap * CGFloat(max(rows - 1, 0)) }

	init(height: CGFloat, of count: Int) {
		let wanted = min(count, 2)
		let roomy = Self.named(height, bar: 6, lead: Spacing.s1)
		let tight = Self.named(height, bar: 3, lead: Spacing.s0)
		showsText = max(roomy, tight) >= wanted
		let isTight = roomy < wanted && showsText
		bar = isTight ? 3 : 6
		lead = isTight ? Spacing.s0 : Spacing.s1
		rows = min(count, showsText ? (isTight ? tight : roomy) : Int((height + Spacing.s1) / (6 + Spacing.s1)))
	}

	private static func named(_ height: CGFloat, bar: CGFloat, lead: CGFloat) -> Int {
		Int((height + Spacing.s2) / (text + lead + bar + Spacing.s2))
	}
}
