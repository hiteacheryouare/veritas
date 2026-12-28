import Testing
@testable import VeritasDesign

struct CardCatalogTests {
	private func found(_ query: String, first: CardCategory = .foodAndDrink) -> [String] {
		CardCatalog.shelves(first: first, matching: query).flatMap(\.designs).map(\.id)
	}

	@Test func theKindsOwnCategoryComesFirstAndPatternsLast() {
		for first in CardCategory.allCases where first != .patterns {
			let shelves = CardCatalog.shelves(first: first)
			#expect(shelves.first?.category == first && shelves.last?.category == .patterns)
			#expect(shelves.flatMap(\.designs).count == CardDesigns.all.count)
		}
		#expect(CardCatalog.shelves(first: .patterns).first?.category == .patterns)
	}

	@Test func everyPieceTypedStartsAWord() {
		#expect(found("latte").contains("coffee"))
		#expect(found("LAT CUP") == found("latte cup"))
		#expect(!found("atte").contains("coffee"))
		#expect(found("8 bit").contains("games") && found("8-bit").contains("games"))
		#expect(found("café").contains("coffee"))
		#expect(found("latte castle").isEmpty)
		#expect(found("  ").count == CardDesigns.all.count)
	}

	@Test func aCategoryOrAColorFindsItsDesigns() {
		let shelf = CardCatalog.shelves(first: .foodAndDrink, matching: "transit").first { $0.category == .transit }
		#expect(shelf?.designs.count == CardDesigns.all.count { $0.category == .transit })
		let design = CardDesigns.all[0]
		#expect(found(design.colorways[1].name).contains(design.id))
	}

	@Test func aNewCardStartsOnADesignNoCardHas() {
		let credit = CardDesigns.all.filter { $0.category == .credit }.map(\.id)
		#expect(CardCatalog.suggestion(from: .credit, besides: []).id == credit[0])
		#expect(CardCatalog.suggestion(from: .credit, besides: [credit[0]]).id == credit[1])
		#expect(CardCatalog.suggestion(from: .credit, besides: Set(credit)).id == credit[0])
	}

	@Test func categoriesHaveTheNamesInCardWords() throws {
		let text = try String(contentsOf: CardArtTests.repository.appending(path: "design/card-words.md"), encoding: .utf8)
		let headings = text.split(whereSeparator: \.isNewline).filter { $0.hasPrefix("## ") }.map { String($0.dropFirst(3)) }
		#expect(Array(headings.dropFirst()) == CardCategory.allCases.map(\.name))
	}
}
