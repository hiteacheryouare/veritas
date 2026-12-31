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
		case .bills:
			"We couldn't add the transactions set to auto-post, so your balances may be missing some. We'll try again every few minutes."
		case .interest:
			"We couldn't add the interest that's due, so your balances may be missing some. We'll try again every few minutes."
		case .billsAndInterest:
			"We couldn't add the transactions set to auto-post or the interest that's due, so your balances may be missing some. We'll try again every few minutes."
		case .interestOn(_, let name):
			"We aren't adding interest to \(name) because one of its amounts is too large for us to work with. Look through its transactions for one that was typed or imported wrong."
		}
	}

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
