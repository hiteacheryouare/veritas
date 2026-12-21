import CoreGraphics

public enum Spacing {
	public static let s1: CGFloat = 4
	public static let s2: CGFloat = 8
	public static let s3: CGFloat = 12
	public static let s4: CGFloat = 16
	public static let s5: CGFloat = 24
	public static let s6: CGFloat = 32
	public static let s7: CGFloat = 48
}

public enum Size {
	public static let row: CGFloat = 40
	public static let rowDense: CGFloat = 24
	public static let control: CGFloat = 32
	public static let controlSmall: CGFloat = 26
	public static let controlXL: CGFloat = 44
	public static let sidebar: CGFloat = 252
	public static let inspector: CGFloat = 340
	public static let conversation: CGFloat = 680
	public static let bar: CGFloat = 6
	public static let ring: CGFloat = 52
	public static let ringLarge: CGFloat = 96
	/// The multi-month budget's pinned envelope column, and the narrowest a month column gets.
	public static let budgetEnvelopeColumn: CGFloat = 220
	public static let budgetMonthColumn: CGFloat = 240
}

/// How far the page behind an overlay blurs.
public enum Blur {
	public static let scrim: CGFloat = 8
}

public enum Radius {
	public static let window: CGFloat = 24
	public static let panel: CGFloat = 18
	public static let sheet: CGFloat = 20
	public static let section: CGFloat = 12
	public static let control: CGFloat = 8
	public static let field: CGFloat = 6
	public static let bar: CGFloat = 3
}
