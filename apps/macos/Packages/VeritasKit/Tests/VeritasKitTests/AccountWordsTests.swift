import Testing
import VeritasCore
@testable import VeritasKit

/// The sentences that explain a net worth unlike the open accounts' totals (ST-12.9).
struct AccountWordsTests {
	private let format = MoneyFormat()

	@Test(arguments: [
		(NetWorthGap(closed: 1_300, deleted: 0, later: 0), ["$13.00"]),
		(NetWorthGap(closed: 0, deleted: 777, later: 0), ["$7.77"]),
		(NetWorthGap(closed: 0, deleted: 0, later: -7_100), ["-$71.00"]),
		(NetWorthGap(closed: 250_000, deleted: 777, later: -7_100), ["$2,500.00", "$7.77", "-$71.00"])
	])
	func onlyPartsThatArentZeroGetASentenceWithTheirSign(gap: NetWorthGap, amounts: [String]) {
		let sentences = AccountWords.gap(gap, format: format)
		#expect(sentences.count == amounts.count)
		for (sentence, amount) in zip(sentences, amounts) {
			#expect(sentence.replacing("\u{2212}", with: "-").contains(amount), "\(sentence)")
		}
	}
}
