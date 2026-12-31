import VeritasCore

/// What the last background check couldn't add, for the one notice about it.
/// A failure that stopped every entry comes before one account's.
public enum UnaddedEntries: Hashable, Sendable {
	case bills
	case interest
	case billsAndInterest
	case interestOn(id: String, name: String)

	public init?(scheduleProblem: String?, interestProblem: InterestProblem?) {
		switch (scheduleProblem, interestProblem) {
		case (nil, nil): return nil
		case (.some, .failed): self = .billsAndInterest
		case (.some, _): self = .bills
		case (nil, .failed): self = .interest
		case (nil, .skipped(let id, let name)): self = .interestOn(id: id, name: name)
		}
	}

	public var words: String {
		switch self {
		case .bills: Self.notice("We couldn't add the transactions that are due", missing: "some of them")
		case .interest: Self.notice("We couldn't add the interest that's due", missing: "some of it")
		case .billsAndInterest: "\(Self.nothingAdded.title). \(Self.nothingAdded.message)"
		case .interestOn(_, let name):
			"We aren't adding interest to \(name) because one of its amounts is too large for us to work with. Look through its transactions for one that was typed or imported wrong."
		}
	}

	static let nothingAdded = (title: "We couldn't add the transactions and interest that are due", message: line(missing: "some of them"))

	private static func line(missing: String) -> String {
		"Your balances may be missing \(missing). We'll try again every few minutes while this budget is open."
	}

	private static func notice(_ title: String, missing: String) -> String { "\(title). \(line(missing: missing))" }

	public var page: Destination {
		switch self {
		case .bills, .billsAndInterest: .screen(.bills)
		case .interest: .screen(.accounts)
		case .interestOn(let id, _): .account(id: id)
		}
	}

	public var showPage: String {
		switch self {
		case .bills, .billsAndInterest: BillWords.show(.bills)
		case .interest: BillWords.show(.accounts)
		case .interestOn: InterestWords.showAccount
		}
	}
}

public extension BudgetOverview {
	var unaddedEntries: UnaddedEntries? {
		UnaddedEntries(scheduleProblem: scheduleProblem, interestProblem: interestProblem)
	}
}
