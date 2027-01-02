import Testing
@testable import VeritasKit

/// Each empty screen has one title, in the voice of .agents/VOICE.md.
struct DelightWordsTests {
	private static let titles: [String: String] = [
		"bills": DelightWords.Empty.billsTitle,
		"scheduled transactions": DelightWords.Empty.scheduledTitle,
		"goals": DelightWords.Empty.goalsTitle,
		"suggestions": DelightWords.Empty.suggestionsTitle,
		"what-ifs": DelightWords.Empty.whatIfsTitle,
		"accounts": DelightWords.Empty.accountsTitle,
		"register": DelightWords.Empty.registerTitle,
		"combined register": DelightWords.Empty.combinedRegisterTitle,
		"rules": DelightWords.Empty.rulesTitle,
		"tags": DelightWords.Empty.tagsTitle,
		"dashboards": DelightWords.Empty.dashboardsTitle,
		"dashboard": DelightWords.Empty.dashboardTitle("Monthly"),
		"Wrapped archive": DelightWords.Empty.wrappedArchiveTitle,
		"recent budgets": DelightWords.Empty.recentBudgetsTitle
	]

	@Test func noTitleSaysIOrUsesAnEmDashOrStacksEmoji() {
		for (screen, line) in Self.titles {
			#expect(!line.isEmpty, "\(screen)")
			let words = line.split(whereSeparator: { !$0.isLetter && $0 != "'" })
			#expect(!words.contains("I") && !words.contains("I'm") && !words.contains("I'll") && !words.contains("my"), "\(line)")
			#expect(!line.contains("—") && !line.contains("–"), "\(line)")
			#expect(!line.contains("!!"), "\(line)")
			#expect(line.unicodeScalars.filter { $0.properties.isEmojiPresentation }.count <= 1, "\(line)")
		}
	}
}
