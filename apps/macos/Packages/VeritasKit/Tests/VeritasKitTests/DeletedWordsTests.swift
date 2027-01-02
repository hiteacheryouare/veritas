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
		#expect(split == Deleted("Deleted the transaction and the whole split it matched in Joint checking", saysMore: true))
		let other = AccountWords.deleted(1, with: .rows(accountName: "Rainy day", rows: 1))
		#expect(other == Deleted("Deleted the transaction and its matching row in Rainy day", saysMore: true))
		let two = AccountWords.deleted(1, with: .rows(accountName: "Rainy day", rows: 2))
		#expect(two == Deleted("Deleted the transaction and its 2 matching rows in Rainy day", saysMore: true))
		let several = AccountWords.deleted(4, with: .several(splits: false))
		#expect(several == Deleted("Deleted 4 transactions and their matching rows in other accounts", saysMore: true))
		let one = AccountWords.deleted(1, with: .several(splits: false))
		#expect(one.message == "Deleted the transaction and its matching rows in other accounts")
		let splits = AccountWords.deleted(4, with: .several(splits: true))
		#expect(splits == Deleted("Deleted 4 transactions and their matching rows in other accounts, including whole splits", saysMore: true))
		#expect(![split, several, splits].contains { $0.message.contains("payment") || $0.message.contains("loan") }, "the other side may be a paycheck or a card, not a loan's payment")
	}

	@Test func aReconciledRowAddsToWhateverElseTheDeleteSays() {
		let alone = AccountWords.deleted(1, with: nil, reconciled: ["Joint checking"])
		#expect(alone == Deleted("Deleted the transaction. It was reconciled, so Joint checking may no longer match its statement", saysMore: true))
		let transfer = AlsoDeleted.rows(accountName: "Rainy day", rows: 1)
		let both = AccountWords.deleted(1, with: transfer, reconciled: ["Rainy day"])
		#expect(both.message == "Deleted the transaction and its matching row in Rainy day. Some of this was reconciled, so Rainy day may no longer match its statement")
		let several = AccountWords.deleted(4, with: nil, reconciled: ["Joint checking", "Rainy day"])
		#expect(several.message == "Deleted 4 transactions. Some of this was reconciled, so 2 accounts may no longer match their statements")
		#expect(!AccountWords.deleted(4, with: nil, reconciled: []).message.contains("reconciled"))
	}

	@Test func aKeptValueAndInterestTurnedOffAreNamed() {
		let format = MoneyFormat()
		let value = AccountWords.deletedValue(startingBalance: 30_000_000, format: format)
		#expect(value == Deleted("Deleted the value and kept \(format.currency(30_000_000)) as the starting balance", saysMore: true))
		let rate = InterestWords.deletedRate(turnsOff: "Car loan")
		#expect(rate == Deleted("Deleted the rate and turned off interest for Car loan", saysMore: true))
	}
}
