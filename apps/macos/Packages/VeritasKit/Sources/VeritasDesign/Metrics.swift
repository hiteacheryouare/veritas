import CoreGraphics

public enum Spacing {
	/// A line that belongs to the line above it: a title to its subtitle, a figure to its caption.
	public static let s0: CGFloat = 2
	public static let s1: CGFloat = 4
	public static let s2: CGFloat = 8
	public static let s3: CGFloat = 12
	public static let s4: CGFloat = 16
	public static let s5: CGFloat = 24
	public static let s6: CGFloat = 32
	public static let s7: CGFloat = 48
	public static let s8: CGFloat = 64
}

public enum Size {
	public static let row: CGFloat = 40
	public static let rowDense: CGFloat = 24
	public static let controlSmall: CGFloat = 24
	/// The year's coin at the end of a sidebar row.
	public static let sidebarCoin: CGFloat = 17
	public static let control: CGFloat = 28
	public static let controlLarge: CGFloat = 36
	public static let controlXL: CGFloat = 44
	/// The check in its woven ring, by "All assigned".
	public static let wovenCheck: CGFloat = 60
	/// The coin on an empty page, and in an empty window.
	public static let blankCoin: CGFloat = 64
	public static let blankCoinLarge: CGFloat = 88
	public static let sidebar: CGFloat = 252
	public static let bar: CGFloat = 6
	public static let ring: CGFloat = 52
	public static let ringLarge: CGFloat = 96
	public static let symbol: CGFloat = 20
	public static let dialogConfirm: CGFloat = 400
	public static let dialogSmall: CGFloat = 440
	public static let dialogMedium: CGFloat = 560
	public static let dialogLarge: CGFloat = 800
	public static let dialogLargeHeight: CGFloat = 540
	public static let palette: CGFloat = 640
	public static let popover: CGFloat = 320
	public static let conversation: CGFloat = 680
	public static let onboardingPane: CGFloat = 520
	/// The multi-month budget's pinned envelope column, and the narrowest a month column gets.
	public static let budgetEnvelopeColumn: CGFloat = 220
	public static let budgetMonthColumn: CGFloat = 252
	/// The multi-month budget's row, its month header, and the bar under a month's figures.
	public static let budgetMonthRow: CGFloat = 32
	public static let budgetMonthHeader: CGFloat = 64
	public static let budgetMonthBar: CGFloat = 3
	/// The one-month budget's column header, at rest and stuck under the toolbar.
	public static let pinnedHeader: CGFloat = 32
	/// A week in the bill calendar, at least this tall.
	public static let calendarRow: CGFloat = 104
	public static let iconTileLarge: CGFloat = 40
	public static let iconTile: CGFloat = 24
	public static let iconTileSmall: CGFloat = 20
	/// The strip along the bottom of a wallet card, at every card width.
	public static let cardStrip: CGFloat = 52
	/// A card in the sidebar. Its height follows from a real card's shape.
	public static let cardMini: CGFloat = 22
	/// The art in a card's register, the same in a narrow window, and in a bank account's register.
	public static let cardHeader: CGFloat = 256
	public static let cardHeaderNarrow: CGFloat = 200
	public static let cardSmall: CGFloat = 112
}

/// How far the page behind an overlay blurs.
public enum Blur {
	public static let scrim: CGFloat = 8
}

public enum Radius {
	public static let window: CGFloat = 24
	public static let panel: CGFloat = 18
	public static let dialog: CGFloat = 20
	public static let section: CGFloat = 12
	public static let control: CGFloat = 8
	public static let field: CGFloat = 6
	public static let bar: CGFloat = 3
}
