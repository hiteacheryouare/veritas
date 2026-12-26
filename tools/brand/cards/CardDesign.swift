import CoreGraphics

/// Where a design sits in the picker. The picker opens on the first category of the kind being added.
public enum CardCategory: String, CaseIterable, Sendable {
	case foodAndDrink, funAndHobbies, shopping, occasions, everyday, credit, transit, patterns
}

public struct CardDesign: Sendable {
	/// Stored with the card. Never renamed once shipped.
	public let id: String
	/// A placeholder until content-writer names them.
	public let name: String
	public let category: CardCategory
	public let colorways: [CardColorway]
	/// What a 20 by 13 point card in the sidebar shows: a point on the art, and how far to zoom in.
	public let focus: (x: CGFloat, y: CGFloat, zoom: CGFloat)
	let draw: @Sendable (CardPen, CardTints) -> Void

	public init(_ id: String, _ name: String, _ category: CardCategory, focus: (x: CGFloat, y: CGFloat, zoom: CGFloat) = (428, 270, 1), _ colorways: [CardColorway], draw: @escaping @Sendable (CardPen, CardTints) -> Void) {
		self.id = id
		self.name = name
		self.category = category
		self.focus = focus
		self.colorways = colorways
		self.draw = draw
	}

	public func marks(_ colorway: Int = 0, isDark: Bool) -> [CardMark] {
		let tints = CardTints(colorways[min(colorway, colorways.count - 1)], isDark: isDark)
		let pen = CardPen(tints)
		draw(pen, tints)
		return pen.marks
	}
}
