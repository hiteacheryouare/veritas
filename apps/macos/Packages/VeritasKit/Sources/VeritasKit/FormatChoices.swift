import VeritasCore

/// What Settings, Budget offers for the number format and the symbol, worded as Actual's Settings words it (CLS-12.24).
public enum FormatChoices {
	public static let numberStyles: [NumberStyle] = [.commaDot, .dotComma, .spaceComma, .apostropheDot, .commaDotIn]

	/// `1,000.33`, or `1,000` while decimal places are hidden.
	public static func numberFormatLabel(_ style: NumberStyle, hidesDecimals: Bool) -> String {
		let whole: String
		switch style {
		case .commaDot: whole = "1,000"
		case .dotComma: whole = "1.000"
		case .spaceComma: whole = "1\u{202F}000"
		case .apostropheDot: whole = "1\u{2019}000"
		case .commaDotIn: whole = "1,00,000"
		}
		guard !hidesDecimals else { return whole }
		return whole + (style == .dotComma || style == .spaceComma ? ",33" : ".33")
	}

	/// `Before amount (e.g. $100)`. A budget whose currency has no symbol shows `$`, as Actual does.
	public static func symbolPositionLabel(symbolFirst: Bool, symbol: String, space: Bool) -> String {
		let shown = symbol.isEmpty ? "$" : symbol
		let gap = space ? " " : ""
		return symbolFirst ? "Before amount (e.g. \(shown)\(gap)100)" : "After amount (e.g. 100\(gap)\(shown))"
	}
}
