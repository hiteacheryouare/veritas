import Testing
import VeritasCore
@testable import VeritasKit

/// v18: how the shell tells a stored goal icon's two kinds apart.
struct GoalIconTests {
	@Test func allASCIIIsOneOfOurIconsAndAnythingElseAnEmoji() {
		#expect(GoalIcon("laptop") == .symbol("laptop"))
		#expect(GoalIcon("game-controller") == .symbol("game-controller"))
		#expect(GoalIcon("🗾") == .emoji("🗾"))
		#expect(GoalIcon("❤️") == .emoji("❤️"))
		#expect(GoalIcon("1️⃣") == .emoji("1️⃣"), "a keycap starts with an ASCII digit but isn't all ASCII")
		#expect(GoalIcon(nil) == nil)
		#expect(GoalIcon("") == nil)
		#expect(GoalIcon("🗾")?.stored == "🗾")
	}

	@Test func everyIconTheCoreListsHasASymbolAndThePickersOfferNoOther() {
		let icons = Set(iconNames())
		#expect(Set(IconSymbols.names.keys) == icons)
		#expect(Set(IconSymbols.names.values).count == icons.count)
		#expect(Set(GoalIcon.symbols).count == GoalIcon.symbols.count)
		#expect(icons.isSuperset(of: GoalIcon.symbols) && icons.isSuperset(of: IconCatalog.all.map(\.symbol)))
		#expect(GoalIcon.systemName("spaceship") == nil)
	}
}
