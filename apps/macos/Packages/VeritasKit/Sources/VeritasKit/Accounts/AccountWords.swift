import VeritasCore

/// Why net worth isn't on budget plus off budget (docs/finance/statements.md ST-12.9).
public enum AccountWords {
	/// One sentence for each part that isn't 0.
	public static func gap(_ gap: NetWorthGap, format: MoneyFormat) -> [String] {
		[
			gap.closed == 0 ? nil : "Net worth also counts \(format.currency(gap.closed)) in closed accounts.",
			gap.deleted == 0 ? nil : "Net worth also counts \(format.currency(gap.deleted)) in deleted accounts.",
			gap.later == 0 ? nil : "Net worth leaves out \(format.currency(gap.later)) in transactions dated after today."
		].compactMap(\.self)
	}
}
