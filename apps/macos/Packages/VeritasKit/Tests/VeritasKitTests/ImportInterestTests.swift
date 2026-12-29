import Testing
import VeritasCore
@testable import VeritasKit

/// What "Is this the interest?" offers for a bank's line, and how the review counts it (INT-7).
struct ImportInterestTests {
	private static let ours: Int64 = 3_123
	private static let every: [ImportRowAction] = [.skip, .add, .attach, .asInterest]

	private static func row(_ figure: ImportInterestFigure, has existing: Int64?, asks: Bool, amount: Int64 = 3_110, allowed: [ImportRowAction] = every) -> ImportPreviewRow {
		let entered = existing.map { ImportExistingRow(transactionId: "ours", date: "2026-10-31", amount: $0, payee: nil, notes: nil, reconciled: false) }
		return ImportPreviewRow(
			index: 0, date: "2026-10-31", amount: amount, payee: "Interest payment", notes: nil, splitLines: 0,
			status: .interest(interest: ImportInterest(start: "2026-10-01", end: "2026-10-31", figure: figure, estimate: nil, existing: entered, asks: asks)),
			defaultAction: .skip, allowedActions: allowed
		)
	}

	@Test func theChoicesFollowWhatTheMonthHas() {
		#expect(Self.row(.missing, has: nil, asks: true).interestChoices == [.asInterest, .add])
		#expect(Self.row(.estimate, has: Self.ours, asks: false).interestChoices == [.asInterest, .attach, .add])
		#expect(Self.row(.own, has: Self.ours, asks: false).interestChoices == [.attach, .asInterest])
		#expect(Self.row(.own, has: Self.ours, asks: true).interestChoices == [.attach, .asInterest, .add])
		#expect(Self.row(.locked, has: Self.ours, asks: false).interestChoices == [.attach, .add])
		#expect(Self.row(.locked, has: Self.ours, asks: false, allowed: [.skip, .add]).interestChoices == [.add], "never one the core won't take")
	}

	@Test func aSureMatchForTheSameAmountAsksNothing() {
		#expect(!Self.row(.estimate, has: 3_110, asks: false).asksAboutInterest)
		#expect(Self.row(.estimate, has: Self.ours, asks: false).asksAboutInterest)
		#expect(!Self.row(.banks, has: Self.ours, asks: false).asksAboutInterest)
		#expect(Self.row(.missing, has: nil, asks: true).asksAboutInterest)
	}

	@Test func aMonthWithNothingYetIsAddedAsItsInterest() {
		let missing = Self.row(.missing, has: nil, asks: false)
		#expect(missing.addsInterest && missing.including == .asInterest && missing.adds(.asInterest))
		let estimated = Self.row(.estimate, has: Self.ours, asks: false)
		#expect(!estimated.addsInterest && !estimated.adds(.asInterest), "it replaces a row rather than adding one")
	}

	@Test func oneLostRowIsSaidAsOne() {
		#expect(InterestWords.lost(1) == "1 entry looks like interest we added to a loan, but Net profit isn't counting it.")
		#expect(InterestWords.lost(4) == "4 entries look like interest we added to a loan, but Net profit isn't counting them.")
	}

	@Test func theReviewSaysHowManyEstimatesItReplaces() {
		#expect(ImportWords.summary(adding: 2, linking: 0, interest: 1) == "Adds 2 transactions and replaces 1 interest estimate with your bank's figure.")
		#expect(ImportWords.summary(adding: 1, linking: 1, interest: 2) == "Adds 1 transaction, links 1 to a transaction you entered and replaces 2 interest estimates with your bank's figures.")
		#expect(ImportWords.summary(adding: 0, linking: 0) == "Nothing is selected.")
	}
}
