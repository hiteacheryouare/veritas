import Testing
@testable import VeritasKit

/// Add Card files each card by the question it answers (design/layouts.md §17).
struct CardGroupTests {
	/// A kind left out can't be added at all, and a person's own reports have the one group that isn't about kinds.
	@Test(arguments: WidgetKind.allCases.filter { $0 != .customReport })
	func everyBuiltInCardHasOneHomeBesidesSuggested(kind: WidgetKind) {
		let homes = CardGroup.allCases.filter { $0 != .suggested && $0.kinds.contains(kind) }
		#expect(homes.count == 1, "\(kind.title) is in \(homes)")
	}
}
