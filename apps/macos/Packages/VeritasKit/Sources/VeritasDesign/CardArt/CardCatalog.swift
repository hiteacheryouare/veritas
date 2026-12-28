import Foundation

public extension CardCategory {
	/// What `design/card-words.md` calls it.
	var name: String {
		switch self {
		case .foodAndDrink: "Food and drink"
		case .funAndHobbies: "Fun and hobbies"
		case .shopping: "Shopping"
		case .occasions: "Occasions"
		case .everyday: "Everyday"
		case .credit: "Credit"
		case .transit: "Transit"
		case .patterns: "Patterns"
		}
	}
}

/// The design picker's shelves (design/components.md, Card design picker).
public struct CardShelfOfDesigns: Identifiable, Sendable {
	public let category: CardCategory
	public let designs: [CardDesign]
	public var id: CardCategory { category }
}

public enum CardCatalog {
	/// Every design with the category that suits a kind of card first and Patterns last, narrowed to
	/// what someone typed.
	public static func shelves(first: CardCategory, matching query: String = "") -> [CardShelfOfDesigns] {
		let pieces = words(query)
		let order = [first] + CardCategory.allCases.filter { $0 != first && $0 != .patterns } + (first == .patterns ? [] : [.patterns])
		return order.compactMap { category in
			let designs = CardDesigns.all.filter { $0.category == category && matches($0, pieces) }
			return designs.isEmpty ? nil : CardShelfOfDesigns(category: category, designs: designs)
		}
	}

	/// The first design in a category that no other card uses, or its first when all are taken.
	public static func suggestion(from category: CardCategory, besides used: Set<String>) -> CardDesign {
		let designs = CardDesigns.all.filter { $0.category == category }
		return designs.first { !used.contains($0.id) } ?? designs.first ?? CardArt.unknown
	}

	private static func matches(_ design: CardDesign, _ pieces: [String]) -> Bool {
		guard !pieces.isEmpty else { return true }
		let words = searchable[design.id] ?? []
		return pieces.allSatisfy { piece in words.contains { $0.hasPrefix(piece) } }
	}

	private static let searchable: [String: Set<String>] = Dictionary(uniqueKeysWithValues: CardDesigns.all.map { design in
		let text = [design.name, design.category.name] + design.colorways.map(\.name) + design.words.search
		return (design.id, Set(text.flatMap(words)))
	})

	private static func words(_ text: String) -> [String] {
		text.replacingOccurrences(of: "-", with: " ")
			.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
			.split(whereSeparator: \.isWhitespace).map(String.init)
	}
}
