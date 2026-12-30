#if DEBUG
import Foundation
import VeritasCore

/// What the stub says an import of "january.qif" would do, so a UI test can
/// review, choose and apply without a bank file or a file panel.
enum StubImports {
	static let fileName = "january.qif"

	static let yours = ImportExistingRow(
		transactionId: "typed", date: "2026-01-06", amount: -4_599, payee: "Fernwood Market", notes: "my note", reconciled: false
	)

	static var preview: ImportPreview {
		func row(_ index: UInt32, _ payee: String, _ amount: Int64, _ status: ImportRowStatus, allowed: [ImportRowAction]) -> ImportPreviewRow {
			let isNew: Bool = if case .new = status { true } else { false }
			return ImportPreviewRow(
				index: index, date: "2026-01-05", amount: amount, payee: payee, notes: nil, splitLines: 0,
				status: status, defaultAction: isNew ? .add : .skip, allowedActions: allowed
			)
		}
		return ImportPreview(
			provider: "qif",
			statements: [ImportStatement(index: 0, label: "Checking", rows: 5)],
			statement: 0,
			rows: [
				row(0, "Lantern Coffee", -450, .new, allowed: [.skip, .add]),
				row(1, "ACME Payroll", 250_000, .new, allowed: [.skip, .add]),
				row(2, "Fernwood Market", -4_599, .matched(existing: yours, others: 0), allowed: [.skip, .add, .attach]),
				row(3, "Opening Balance", 500_000, .heldBack(reason: .openingBalance), allowed: [.skip, .add]),
				row(4, "Corner Cafe", -1_200, .duplicate(kind: .alreadyImported), allowed: [.skip])
			],
			losses: ["1 memorized transaction was left out."],
			warnings: [],
			dateOrderAssumed: nil,
			ledgerBalance: nil,
			currencyMismatch: nil,
			startingBalanceDate: nil
		)
	}

	/// An investment statement for the stub's Brokerage: two cash legs and the
	/// value on its as-of date (VAL-10.5).
	static var statement: ImportPreview {
		func leg(_ index: UInt32, _ payee: String, _ amount: Int64) -> ImportPreviewRow {
			ImportPreviewRow(
				index: index, date: "2026-10-15", amount: amount, payee: payee, notes: nil, splitLines: 0,
				status: .new, defaultAction: .add, allowedActions: [.skip, .add]
			)
		}
		return ImportPreview(
			provider: "ofx",
			statements: [ImportStatement(index: 0, label: "Investment …6789", rows: 2)],
			statement: 0,
			rows: [leg(0, "Deposit", 50_000), leg(1, "Withdrawal", -20_000)],
			losses: ["3 entries inside the account were not imported."],
			warnings: [],
			dateOrderAssumed: nil,
			ledgerBalance: nil,
			currencyMismatch: nil,
			startingBalanceDate: nil,
			statementValue: ImportStatementValue(
				date: "2026-10-31", value: 3_550_000, replacesLine: nil, unchanged: false,
				movedLine: "Money in minus money out is 300.00 on the statement, and 0.00 for the transfers already recorded in this account on those dates.", summedRows: nil
			)
		)
	}
}
#endif
