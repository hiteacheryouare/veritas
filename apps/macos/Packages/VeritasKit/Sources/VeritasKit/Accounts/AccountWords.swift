import VeritasCore

/// Why net worth isn't on budget plus off budget (docs/finance/statements.md ST-12.9).
public enum AccountWords {
	/// One sentence for each part that isn't 0.
	public static func gap(_ gap: NetWorthGap, format: MoneyFormat) -> [String] {
		[
			gap.closed == 0 ? nil : "Closed accounts hold \(format.currency(gap.closed)), which On budget and Off budget don't include.",
			gap.deleted == 0 ? nil : "Deleted accounts still hold \(format.currency(gap.deleted)), which net worth counts and On budget and Off budget don't.",
			gap.later == 0 ? nil : "Transactions dated after today come to \(format.currency(gap.later)), which isn't in net worth yet."
		].compactMap(\.self)
	}
}
