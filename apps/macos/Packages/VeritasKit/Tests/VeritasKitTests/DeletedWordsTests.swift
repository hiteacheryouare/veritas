import Testing
import VeritasCore
@testable import VeritasKit

struct DeletedWordsTests {
	@Test func aPlainDeleteSaysOnlyWhatWasChosen() {
		#expect(AccountWords.deleted(1, with: nil) == Deleted("Deleted the transaction"))
		#expect(AccountWords.deleted(3, with: nil) == Deleted("Deleted 3 transactions"))
		#expect(AccountWords.deletedValue(startingBalance: nil, format: MoneyFormat()) == Deleted("Deleted the value"))
		#expect(InterestWords.deletedRate(turnsOff: nil) == Deleted("Deleted the rate"))
	}

	@Test func aDeleteThatTookMoreNamesIt() {
		let split = AccountWords.deleted(1, with: .split(accountName: "Joint checking"))
		#expect(split.saysMore && split.message.contains("whole transaction in Joint checking"))
		let other = AccountWords.deleted(1, with: .rows(accountName: "Rainy day", rows: 1))
		#expect(other.saysMore && other.message.contains("matching row in Rainy day"))
		let two = AccountWords.deleted(1, with: .rows(accountName: "Rainy day", rows: 2))
		#expect(two.saysMore && two.message.contains("2 matching rows in Rainy day"))
		let several = AccountWords.deleted(4, with: .several(splits: false))
		#expect(several.saysMore && several.message.contains("4 transactions") && several.message.contains("other accounts") && !several.message.contains("whole"))
		let splits = AccountWords.deleted(4, with: .several(splits: true))
		#expect(splits.saysMore && splits.message.contains("other accounts") && splits.message.contains("whole transactions"))
		#expect(![split, several, splits].contains { $0.message.contains("payment") }, "the other side may be a paycheck or a card, not a loan's payment")
	}

	@Test func aReconciledRowAddsToWhateverElseTheDeleteSays() {
		let alone = AccountWords.deleted(1, with: nil, reconciled: ["Joint checking"])
		#expect(alone.saysMore && alone.message.hasPrefix("Deleted the transaction. "))
		#expect(alone.message.contains("reconciled") && alone.message.contains("Joint checking"))
		let transfer = AlsoDeleted.rows(accountName: "Rainy day", rows: 1)
		let both = AccountWords.deleted(1, with: transfer, reconciled: ["Rainy day"])
		#expect(both.message.hasPrefix(AccountWords.deleted(1, with: transfer).message) && both.message.contains("reconciled"))
		let several = AccountWords.deleted(4, with: nil, reconciled: ["Joint checking", "Rainy day"])
		#expect(several.message.contains("reconciled") && several.message.contains("2 accounts"))
		#expect(!AccountWords.deleted(4, with: nil, reconciled: []).message.contains("reconciled"))
	}

	@Test func aKeptValueAndInterestTurnedOffAreNamed() {
		let value = AccountWords.deletedValue(startingBalance: 30_000_000, format: MoneyFormat())
		#expect(value.saysMore && value.message.contains(MoneyFormat().currency(30_000_000)) && value.message.contains("starting balance"))
		let rate = InterestWords.deletedRate(turnsOff: "Car loan")
		#expect(rate.saysMore && rate.message.contains("off for Car loan"))
	}
}
