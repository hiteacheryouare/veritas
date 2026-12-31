import VeritasCore

/// Report copy, as docs/finance/statements.md ST-10 has it. Labels never filter
/// anything out.
public enum ReportWords {
	public static let unreviewedNote = "These rows have no envelope, so they're left out of Net cash flow. A positive amount is money that left, and a negative one is money that came in."
	public static let unallocatedCaption = "Money not yet spent, saved or paid toward debt"
	public static let unallocatedAction = "Show income and outflow totals"
	public static let addedInterest = "Interest added to loans"
	public static let addBackInterest = "Add back interest added to loans"
	public static let shortfallCaption = "Money drawn from earlier balances"

	/// "Old Gym (hidden, archived)", "(deleted) Old Gym", "Uncategorized".
	public static func category(_ name: String, labels: ReportLabels) -> String {
		if labels.needsReview || name.isEmpty { return EnvelopeWords.uncategorized }
		var suffixes: [String] = []
		if labels.hidden { suffixes.append("hidden") }
		if labels.archived { suffixes.append("archived") }
		if labels.closedGoal { suffixes.append("closed goal") }
		var text = labels.deleted ? "(deleted) \(name)" : name
		if !suffixes.isEmpty { text += " (\(suffixes.joined(separator: ", ")))" }
		return text
	}

	public static func node(_ node: SankeyNode) -> String {
		switch node.key.kind {
		case .incomeCategory, .categoryGroup, .category:
			node.key.id == nil ? EnvelopeWords.uncategorized : category(node.name, labels: node.labels)
		case .refundsAndWithdrawals: "Refunds and withdrawals"
		case .unreviewedTransfersIn: "Unreviewed transfers in"
		case .addedToLoans: "Added to loans (no cash)"
		case .shortfall: "Shortfall"
		case .income: "Total"
		case .savings: "Savings"
		case .debtPaydown: "Debt paydown"
		case .interestAdded: addedInterest
		case .incomeReversals: "Income reversals"
		case .unreviewedTransfers: "Unreviewed transfers"
		case .unallocated: "Unallocated"
		}
	}

	/// "Show 47 transactions", "Show 1 transaction", or `nil` when there's nothing to show.
	public static func showTransactions(_ count: UInt64) -> String? {
		guard count > 0 else { return nil }
		let number = Int(count).formatted(.number.grouping(.automatic))
		return count == 1 ? "Show 1 transaction" : "Show \(number) transactions"
	}

	/// The drilldown button for a Sankey node: Shortfall has none, Unallocated is derived.
	public static func drillAction(for node: SankeyNode) -> String? {
		switch node.key.kind {
		case .shortfall: nil
		case .unallocated: node.count > 0 ? unallocatedAction : nil
		default: showTransactions(node.count)
		}
	}

	/// What the node's button does, or what a node that opens nothing stands for.
	public static func hint(for node: SankeyNode) -> String {
		drillAction(for: node) ?? (node.key.kind == .shortfall ? shortfallCaption : "")
	}

	public static func line(_ line: NetProfitLine) -> String {
		switch line {
		case .income: "Income"
		case .expenses: "Expenses"
		case .addedInterest: addBackInterest
		case .netProfit: "Net profit"
		case .debtPaydown: "Debt paydown"
		case .savings: "Savings"
		case .netCashFlow: "Net cash flow"
		case .unreviewed: "Unreviewed transfers"
		}
	}
}

extension ReportTransaction: Identifiable {}
extension CustomReportItem: Identifiable {}
extension CustomReportGroup: Identifiable {}
extension DashboardPage: Identifiable {}
extension DashboardWidget: Identifiable {}
