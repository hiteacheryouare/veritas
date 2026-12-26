/// What each statement is and what it counts (docs/finance/statements.md ST-1, ST-2, ST-3, ST-6).
public enum StatementWords {
	/// The ⓘ beside the statement's kind.
	public static func what(_ kind: StatementKind) -> String {
		switch kind {
		case .balanceSheet: "What you own and what you owe on one day. The difference is your net worth."
		case .incomeStatement: "What you earned and what you spent over these dates. The difference is your net income."
		case .ownersEquity: "How your net worth got from its figure at the start of these dates to its figure at the end."
		case .cashFlow: "How the balance of your budget accounts moved over these dates, and why."
		}
	}

	/// Details under the paper.
	public static func covers(_ kind: StatementKind) -> String {
		switch kind {
		case .balanceSheet: "It covers every account, on and off budget, through the end of that day."
		case .incomeStatement: "It covers the transactions in your budget accounts. Debt paydown and savings aren't in it."
		case .ownersEquity: "It covers every account, on and off budget."
		case .cashFlow: "It covers your budget accounts only."
		}
	}
}
