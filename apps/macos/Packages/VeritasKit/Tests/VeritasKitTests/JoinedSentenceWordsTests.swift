import Testing
import VeritasCore
import VeritasKit

struct JoinedSentenceWordsTests {
	private static func csv(rows: UInt32, added: UInt32, importedBefore: UInt32 = 0, matched: UInt32 = 0) -> CsvSummary {
		CsvSummary(
			rowsInFile: rows, added: added, importedBefore: importedBefore, repeatedIds: 0, matchedLeftOut: matched,
			linked: 0, notSelected: 0, notImported: 0, moneyIn: 0, moneyOut: 5_000
		)
	}

	private static func ynab(records: UInt32, imported: UInt32, accounts: UInt32, categories: UInt32) -> YnabSummary {
		YnabSummary(
			registerRecords: records, imported: imported, refused: records - imported, accounts: accounts,
			categories: categories, moneyIn: 0, moneyOut: 0, firstMonth: nil, lastMonth: nil
		)
	}

	@Test func aCsvPlanSaysWhatItAddsAndWhatItLeavesOutInTwoSentences() {
		let plan = CsvWords.planLines(Self.csv(rows: 12, added: 10, importedBefore: 1, matched: 1), format: MoneyFormat())
		#expect(Array(plan.prefix(2)) == [
			"This file has 12 rows, and we'll add 10 of them.",
			"We're leaving out 1 that was imported before and 1 that matches an entry you made."
		])
	}

	@Test func aCsvPlanThatAddsNothingSaysSoAndShowsNoTotals() {
		let plan = CsvWords.planLines(Self.csv(rows: 2, added: 0, importedBefore: 2), format: MoneyFormat())
		#expect(plan == ["This file has 2 rows, and we won't add any of them.", "We're leaving out 2 that were imported before."])
	}

	@Test func aOneRowCsvReadsAsOneRow() {
		let plan = CsvWords.planLines(Self.csv(rows: 1, added: 1), format: MoneyFormat())
		#expect(plan.first == "This file has 1 row, and we'll add it.")
		#expect(plan.count == 2, "no left-out line when nothing is left out: \(plan)")
	}

	@Test func aYnabPlanNamesWhatItCreatesInItsOwnSentence() {
		#expect(YnabWords.planLines(Self.ynab(records: 120, imported: 118, accounts: 5, categories: 20), format: MoneyFormat()).first
			== "The register file has 120 rows, and we'll import 118 of them. We'll also create 5 accounts and 20 envelopes.")
		#expect(YnabWords.planLines(Self.ynab(records: 1, imported: 1, accounts: 1, categories: 0), format: MoneyFormat()).first
			== "The register file has 1 row, and we'll import it. We'll also create 1 account.")
	}

	@Test func aYnabPlanThatImportsNothingDropsAlsoAndTheTotals() {
		let plan = YnabWords.planLines(Self.ynab(records: 3, imported: 0, accounts: 1, categories: 1), format: MoneyFormat())
		#expect(plan == ["The register file has 3 rows, and we won't import any of them. We'll create 1 account and 1 envelope."])
	}

	@Test func aKindChangeReadsTheSameForOneMoveOrMany() {
		let one = MigrationKindChange(rows: 2, transfers: 1, amount: 38_550, purchases: 1, kind: .debtPrincipal)
		#expect(UpgradeWords.kindChange(one, format: MoneyFormat(), reverting: false)
			== "1 move of 385.50 between accounts will count as debt paydown instead of spending, and 1 purchase will be flagged as misfiled.")
		let many = MigrationKindChange(rows: 5, transfers: 3, amount: 115_650, purchases: 2, kind: .savings)
		#expect(UpgradeWords.kindChange(many, format: MoneyFormat(), reverting: true)
			== "3 moves between accounts, 1,156.50 in all, will count as spending again instead of savings, and 2 purchases will no longer be flagged as misfiled.")
	}

	@Test func aKindChangeCountsEntriesOnlyWhenOthersChangeToo() {
		let others = MigrationKindChange(rows: 4, transfers: 2, amount: 77_100, purchases: 0, kind: .debtPrincipal)
		#expect(UpgradeWords.kindChange(others, format: MoneyFormat(), reverting: false)
			== "4 entries will change: 2 moves between accounts, 771.00 in all, will count as debt paydown instead of spending.")
		let single = MigrationKindChange(rows: 1, transfers: 0, amount: 0, purchases: 0, kind: .debtPrincipal)
		#expect(UpgradeWords.kindChange(single, format: MoneyFormat(), reverting: false) == "1 entry will change.")
		let purchases = MigrationKindChange(rows: 3, transfers: 0, amount: 0, purchases: 3, kind: .savings)
		#expect(UpgradeWords.kindChange(purchases, format: MoneyFormat(), reverting: false) == "3 purchases will be flagged as misfiled.")
		let purchase = MigrationKindChange(rows: 1, transfers: 0, amount: 0, purchases: 1, kind: .savings)
		#expect(UpgradeWords.kindChange(purchase, format: MoneyFormat(), reverting: true) == "1 purchase will no longer be flagged as misfiled.")
	}

	@Test func aNameThatEndsASentenceKeepsItsOwnMark() {
		#expect(endWithPeriod("Checking") == "Checking.")
		#expect(endWithPeriod("Acme Inc.") == "Acme Inc.")
		#expect(endWithPeriod("Why not?") == "Why not?")
		#expect(endWithPeriod("Go!") == "Go!")
		#expect(endWithPeriod("And so on…") == "And so on…")
		#expect(OnboardingWords.BankFile.added(2, into: "Joint acct.") == "Added 2 transactions to Joint acct.")
		#expect(OnboardingWords.BankFile.added(1, into: "Checking") == "Added 1 transaction to Checking.")
		#expect(InterestWords.deleteLastBody("Car loan (old)") == "This turns off interest for Car loan (old).")
		#expect(ProposalWords.closest(["Corner Co."]) == "The closest name is Corner Co.")
		#expect(ProposalWords.closest(["Rent", "Why not?"]) == "The closest names are Rent and Why not?")
		#expect(ProposalWords.closest(["Rent"]) == "The closest name is Rent.")
		#expect(ImportWords.bankFileDetail(into: "Joint acct.") == "An OFX, QFX, QIF or CSV file, into Joint acct.")
		#expect(ImportWords.bankFileDetail(into: "Checking") == "An OFX, QFX, QIF or CSV file, into Checking.")
	}

	@Test func aRevertWhoseEntriesAreAllGoneSaysNothingChanges() {
		let none = MigrationKindChange(rows: 0, transfers: 0, amount: 0, purchases: 0, kind: .debtPrincipal)
		#expect(UpgradeWords.kindChange(none, format: MoneyFormat(), reverting: true) == "No entries will change.")
	}

	@Test func aGoalsLinesCoverEachMixOfPaceAndReachedMonth() {
		let format = MoneyFormat()
		let paced = UpgradeWords.goalLines(MigrationGoalPreview(reachedMonth: nil, monthly: 5_000, monthsLeft: 1), format: format)
		#expect(paced == [
			"The Goals screen lists it with a suggested \(format.currency(5_000)) a month for 1 month and the month you'd reach it at your current pace.",
			"Wrapped counts it in the year it's reached."
		])
		let unpaced = UpgradeWords.goalLines(MigrationGoalPreview(reachedMonth: nil, monthly: nil, monthsLeft: nil), format: format)
		#expect(unpaced == [
			"The Goals screen lists it. Once it has a pace, the screen also shows the month you'd reach it.",
			"Wrapped counts it in the year it's reached."
		])
		let reached = UpgradeWords.goalLines(MigrationGoalPreview(reachedMonth: Month(year: 2026, month: 3), monthly: nil, monthsLeft: nil), format: format)
		#expect(reached.count == 1)
		#expect(reached.first?.hasPrefix("The Goals screen lists it, and Wrapped counts it as a goal reached in ") == true, "\(reached)")
	}

	@Test func pairsAndImportSummariesJoinIntoOneSentence() {
		#expect(CsvWords.possiblePairs(3) == "We found 3 pairs, and each one you check becomes a single move between two accounts.")
		#expect(CsvWords.possiblePairs(1) == "We found 1 pair. If you check it, it becomes a single move between two accounts.")
		#expect(ImportWords.summary(adding: 3, linking: 1, matchedLeftOut: 2)
			== "Adds 3 transactions and links 1 to a transaction you entered, leaving out 2 that match entries you made.")
		#expect(ImportWords.summary(adding: 0, linking: 2, matchedLeftOut: 1)
			== "Links 2 to transactions you entered, leaving out 1 that matches an entry you made.")
	}
}
