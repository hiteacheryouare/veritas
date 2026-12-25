import Testing
@testable import VeritasMacUI

struct RenamedSettingsSearchTests {
	@Test(arguments: [
		("Back up now", "backups.now"),
		("Working copies on this Mac", "backups.budgets"),
		("Remind me about bills", "nudges.bills"),
		("Show tour", "nudges.tour"),
		("Reset all hints", "nudges.hints"),
		("Answer questions about your budget", "assistant.toggle")
	])
	func aSettingsTitleFromBeforeTheRewriteStillFindsItsControl(_ oldTitle: String, _ target: String) {
		let results = SettingsCatalog.search(oldTitle, groups: SettingsGroup.allCases)
		#expect(results.contains { $0.target == target }, "\(results.map(\.title))")
	}
}
