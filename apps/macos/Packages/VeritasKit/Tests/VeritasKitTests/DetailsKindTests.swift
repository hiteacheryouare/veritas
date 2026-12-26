import Testing
@testable import VeritasKit

/// design/system.md §15: the experience level decides how a Details starts,
/// until the person opens or closes one.
@MainActor
struct DetailsKindTests {
	@Test func onlySomeoneExperiencedStartsWithItOpen() {
		let defaults = InMemoryDefaults()
		#expect(!DetailsKind.suggestion.startsOpen(at: .new, in: defaults))
		#expect(!DetailsKind.suggestion.startsOpen(at: .some, in: defaults))
		#expect(DetailsKind.suggestion.startsOpen(at: .experienced, in: defaults))
	}

	@Test func theirOwnChoiceOutlastsTheLevelUntilTheLevelChanges() {
		let defaults = InMemoryDefaults()
		DetailsKind.suggestion.remember(isOpen: true, in: defaults)
		#expect(DetailsKind.suggestion.startsOpen(at: .new, in: defaults))
		DetailsKind.suggestion.remember(isOpen: false, in: defaults)
		#expect(!DetailsKind.suggestion.startsOpen(at: .experienced, in: defaults))

		DetailsKind.forgetChoices(in: defaults)
		#expect(DetailsKind.suggestion.startsOpen(at: .experienced, in: defaults))
	}
}
