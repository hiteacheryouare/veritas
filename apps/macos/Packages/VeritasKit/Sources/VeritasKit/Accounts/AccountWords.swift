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

	public static func deleted(_ count: Int, with also: AlsoDeleted?, reconciled accounts: [String] = []) -> Deleted {
		let deleted = deleted(count, with: also)
		guard let account = accounts.first else { return deleted }
		let which = count == 1 && also == nil ? "It was" : "Some of this was"
		let mismatch = accounts.count == 1 ? "\(account) may no longer match its statement" : "\(accounts.count) accounts may no longer match their statements"
		return Deleted("\(deleted.message). \(which) reconciled, so \(mismatch)", saysMore: true)
	}

	private static func deleted(_ count: Int, with also: AlsoDeleted?) -> Deleted {
		let rows = count == 1 ? "Deleted the transaction" : "Deleted \(count) transactions"
		let its = count == 1 ? "its" : "their"
		return switch also {
		case nil: Deleted(rows)
		case .split(let account): Deleted("\(rows) and the whole split it matched in \(account)", saysMore: true)
		case .rows(let account, 1): Deleted("\(rows) and its matching row in \(account)", saysMore: true)
		case .rows(let account, let others): Deleted("\(rows) and its \(others) matching rows in \(account)", saysMore: true)
		case .several(splits: false): Deleted("\(rows) and \(its) matching rows in other accounts", saysMore: true)
		case .several(splits: true): Deleted("\(rows) and \(its) matching rows in other accounts, including whole splits", saysMore: true)
		}
	}

	public static func deletedValue(startingBalance: Int64?, format: MoneyFormat) -> Deleted {
		guard let startingBalance else { return Deleted("Deleted the value") }
		return Deleted("Deleted the value and kept \(format.currency(startingBalance)) as the starting balance", saysMore: true)
	}
}

public struct Deleted: Equatable, Sendable {
	public let message: String
	public let saysMore: Bool

	init(_ message: String, saysMore: Bool = false) {
		self.message = message
		self.saysMore = saysMore
	}
}
