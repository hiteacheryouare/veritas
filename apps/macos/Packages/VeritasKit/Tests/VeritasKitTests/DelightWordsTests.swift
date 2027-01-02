import Testing
@testable import VeritasKit

/// The pools in design/system.md §9: forty-odd loading lines and three to
/// five titles for each empty screen but Tags, which has one, in the voice of .agents/VOICE.md.
struct DelightWordsTests {
	private static let titlePools: [String: [String]] = [
		"bills": DelightWords.Empty.billsTitles,
		"scheduled transactions": DelightWords.Empty.scheduledTitles,
		"goals": DelightWords.Empty.goalsTitles,
		"suggestions": DelightWords.Empty.suggestionsTitles,
		"what-ifs": DelightWords.Empty.whatIfsTitles,
		"accounts": DelightWords.Empty.accountsTitles,
		"register": DelightWords.Empty.registerTitles,
		"combined register": DelightWords.Empty.combinedRegisterTitles,
		"rules": DelightWords.Empty.rulesTitles,
		"dashboards": DelightWords.Empty.dashboardsTitles,
		"dashboard": DelightWords.Empty.dashboardTitles("Monthly"),
		"Wrapped archive": DelightWords.Empty.wrappedArchiveTitles,
		"recent budgets": DelightWords.Empty.recentBudgetsTitles
	]

	@Test func thereAreAtLeastFortyDistinctLoadingLinesEachEndingInOneEllipsis() {
		let lines = DelightWords.loadingLines
		#expect(lines.count >= 40)
		#expect(Set(lines).count == lines.count)
		for line in lines {
			#expect(line.hasSuffix("…") && !line.hasSuffix("……") && !line.hasSuffix("...…"), "\(line)")
		}
	}

	@Test func everyEmptyScreenRotatesThreeToFiveDistinctTitles() {
		for (screen, titles) in Self.titlePools {
			#expect((3...5).contains(titles.count), "\(screen)")
			#expect(Set(titles).count == titles.count, "\(screen)")
		}
	}

	@Test func noLineSaysIOrUsesAnEmDashOrStacksEmoji() {
		for line in DelightWords.loadingLines + Self.titlePools.values.flatMap(\.self) + [DelightWords.Empty.tagsTitle] {
			let words = line.split(whereSeparator: { !$0.isLetter && $0 != "'" })
			#expect(!words.contains("I") && !words.contains("I'm") && !words.contains("I'll") && !words.contains("my"), "\(line)")
			#expect(!line.contains("—") && !line.contains("–"), "\(line)")
			#expect(!line.contains("!!"), "\(line)")
			#expect(line.unicodeScalars.filter { $0.properties.isEmojiPresentation }.count <= 1, "\(line)")
		}
	}
}
