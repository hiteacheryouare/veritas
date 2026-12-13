import VeritasCore

/// The words of the withholding offer (docs/finance/to-budget.md TB-12.5,
/// TB-12.7). Every figure is the core's; nothing here adds or compares.
public enum WithholdingWords {
	/// "Assign $1,656.00 of withholding to 6 envelopes?"
	public static func title(_ offer: WithholdingOffer, format: MoneyFormat) -> String {
		"Assign \(format.currency(offer.total)) of withholding to \(count(offer.envelopes))?"
	}

	/// "To Budget will be $2,344.00"
	public static func toBudgetAfter(_ offer: WithholdingOffer, format: MoneyFormat) -> String {
		"To Budget will be \(format.currency(offer.toBudgetAfter))"
	}

	/// An envelope's name, "Health (hidden)" when it is hidden.
	public static func name(_ row: WithholdingRow) -> String {
		row.hidden ? "\(row.name) (hidden)" : row.name
	}

	/// "short $6.00" for an envelope the offer could not fully cover.
	public static func short(_ row: WithholdingRow, format: MoneyFormat) -> String? {
		row.shortBy > 0 ? "short \(format.currency(row.shortBy))" : nil
	}

	/// One row as VoiceOver reads it: "Health (hidden), $150.00, short $50.00".
	public static func line(_ row: WithholdingRow, format: MoneyFormat) -> String {
		[name(row), format.currency(row.amount), short(row, format: format)].compactMap(\.self).joined(separator: ", ")
	}

	/// The CLS-12.20 notice's wording, only while `requiresConfirm` (TB-2.7, TB-12.9).
	public static func notice(_ offer: WithholdingOffer) -> String? {
		offer.requiresConfirm ? ToBudgetWords.oldScalePlanNote : nil
	}

	/// TB-12.7's result line: "Assigned $1,656.00 to 6 envelopes".
	public static func result(_ offer: WithholdingOffer, format: MoneyFormat) -> String {
		ToBudgetWords.result(assigned: offer.total, count: Int(offer.envelopes), counting: .envelopes, format: format)
	}

	private static func count(_ envelopes: UInt32) -> String {
		envelopes == 1 ? "1 envelope" : "\(envelopes) envelopes"
	}
}
