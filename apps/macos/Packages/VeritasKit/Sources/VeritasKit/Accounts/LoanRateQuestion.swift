import VeritasCore

/// A loan's rate above 100% a year is asked about before it's saved, once for each rate typed.
struct LoanRateQuestion {
	/// A rate the loan already has was asked about when it was saved.
	var known: Int64?
	private(set) var asked: Int64?
	private var earlier: Set<Int64> = []

	init(known: Int64? = nil) {
		self.known = known
	}

	/// Asks when the rate needs it. Save goes ahead once the question was on screen.
	mutating func ask(about rateE8: Int64) {
		guard rateE8 != known, !hasAsked(about: rateE8), loanRateNeedsConfirming(rateE8: rateE8) else { return }
		asked = rateE8
		earlier.insert(rateE8)
	}

	func hasAsked(about rateE8: Int64) -> Bool { earlier.contains(rateE8) }

	mutating func typedAnother() { (asked, earlier) = (nil, []) }
}
