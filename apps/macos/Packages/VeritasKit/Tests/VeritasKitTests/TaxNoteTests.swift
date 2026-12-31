import Testing
import VeritasCore
@testable import VeritasKit

/// TAX-4's note follows the core's `negative` flag (contract v16), not a sign test in Swift.
struct TaxNoteTests {
	@Test func theNoteShowsWhenTheCoreFlagsTheTotal() {
		let refunded = TaxBucketTotal(bucket: .medical, inflow: false, total: -1_500, count: 2, negative: true)
		#expect(TaxBuckets.note(for: refunded) == "Refunds and reversals add up to more than what was counted.")
		let counted = TaxBucketTotal(bucket: .medical, inflow: false, total: 6_800, count: 2, negative: false)
		#expect(TaxBuckets.note(for: counted) == nil)
	}

	@Test func swiftDoesNotReadTheSignItself() {
		let unflagged = TaxBucketTotal(bucket: .w2Income, inflow: true, total: -100, count: 1, negative: false)
		#expect(TaxBuckets.note(for: unflagged) == nil, "only the core decides when the note is due")
	}

	@Test func w2IncomeAlwaysSaysItCountsWhatWasRecorded() {
		let format = MoneyFormat()
		let wages = TaxBucketTotal(bucket: .w2Income, inflow: true, total: 500_000, count: 2, negative: false)
		#expect(TaxBuckets.notes(for: wages, format: format) == [
			"This total is what was recorded. A paycheck kept as one deposit counts at take-home pay, which is usually less than the wages on your W-2."
		])
		let repaid = TaxBucketTotal(bucket: .w2Income, inflow: true, total: -100, count: 1, negative: true)
		#expect(TaxBuckets.notes(for: repaid, format: format) == [TaxBuckets.negativeNote, TaxBuckets.takeHomeNote])
		let interest = TaxBucketTotal(bucket: .interestIncome, inflow: true, total: 3_671, count: 1, negative: false)
		#expect(TaxBuckets.notes(for: interest, format: format).isEmpty)
	}
}
