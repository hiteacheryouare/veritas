import VeritasCore

/// A loan's rate above 100% a year is asked about before it's saved, once for each rate typed.
struct LoanRateQuestion {
	/// A rate the loan already has was asked about when it was saved.
	var known: Int64?
	private(set) var asked: Int64?
	private var earlier: Set<Int64> = []

	/// Whether to stop and show the question. The next time for the same rate goes ahead.
	mutating func asks(about rateE8: Int64) -> Bool {
		guard rateE8 != known, !hasAsked(about: rateE8), loanRateNeedsConfirming(rateE8: rateE8) else { return false }
		asked = rateE8
		earlier.insert(rateE8)
		return true
	}

	func hasAsked(about rateE8: Int64) -> Bool { earlier.contains(rateE8) }

	mutating func typedAnother() { (asked, earlier) = (nil, []) }
}
