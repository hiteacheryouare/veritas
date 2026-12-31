#if DEBUG
import Foundation
import VeritasCore
import VeritasKit

/// What the stub says a YNAB export would do, so a UI test can name the budget,
/// type the accounts, answer the income question and create it without a file panel.
/// The blockers follow the core's rules: no account type, no income answer, a name clash.
enum StubYnab {
	static let fileNames = ["Budget - Register.csv", "Budget - Plan.csv"]
	static var files: [YnabFile] { fileNames.map { YnabFile(name: $0, bytes: Data("stub".utf8)) } }

	private static let accounts = ["Checking", "Credit Card"]
	private static let paycheck = YnabSource(group: "Everyday", category: "Paycheck")
	private static let visa = YnabSource(group: "Credit Card Payments", category: "Credit Card")

	static func preview(_ request: YnabRequest) -> YnabPreview {
		let kinds = Dictionary(uniqueKeysWithValues: request.accountTypes.map { ($0.account, $0.kind) })
		let missing = accounts.filter { kinds[$0] == nil }
		var blockers: [YnabBlocker] = []
		if !missing.isEmpty { blockers.append(.accountTypes(accounts: missing)) }
		if request.income == .unanswered { blockers.append(.income) }
		let incomeGroup = request.incomeGroupName ?? "Income"
		if incomeGroup.lowercased() == "everyday" {
			blockers.append(.names(problems: ["Rename the Income group or the Everyday group. Two groups can't share a name."]))
		}
		let leavesOutVisa = request.payment.first { $0.source == visa }?.notImported ?? true
		let picked: YnabSource? = if case .pick(let source) = request.income { source } else { nil }
		let hiding = Set(request.hidden)
		return YnabPreview(
			blockers: blockers,
			summary: YnabSummary(
				registerRecords: 6, imported: 6, refused: 0, accounts: 2, categories: leavesOutVisa ? 3 : 4,
				moneyIn: 250_000, moneyOut: 91_450, firstMonth: Month(year: 2026, month: 10), lastMonth: Month(year: 2026, month: 11)
			),
			losses: [
				"Targets and category notes aren't in a YNAB export. Set goals now lists envelopes that look like savings goals.",
				"1 category has no assigned money and no rows. You can hide it on the category step."
			],
			accounts: accounts.enumerated().map { index, name in
				YnabAccountLine(
					name: name, rows: index == 0 ? 4 : 2, moneyIn: index == 0 ? 250_000 : 0, moneyOut: index == 0 ? 40_000 : 51_450,
					rowsLosingCategory: 0, hasStartingRow: false, evidence: index == 1 ? [.creditCard] : [],
					proposed: index == 1 ? .creditCard : nil, chosen: kinds[name],
					warnings: []
				)
			},
			categories: [
				line("Everyday", "Groceries", .expense, hiding: hiding),
				line("Everyday", "Dining", .expense, hiding: hiding),
				line("Everyday", "Paycheck", picked == paycheck ? .income : .expense, hiding: hiding),
				line("Everyday", "Old envelope", .expense, noActivity: true, hiding: hiding),
				YnabCategoryLine(
					source: visa, rows: 1, inPlan: true, placement: leavesOutVisa ? .notImported : .expense,
					paymentStructure: true, paymentProposal: false, groupIsPayments: true, noActivity: false, hidden: false
				)
			],
			incomeQuestion: YnabIncomeQuestion(candidates: [paycheck], answer: request.income),
			incomeGroup: incomeGroup,
			incomeCategory: picked == nil ? "Income" : nil,
			pickedIncome: picked,
			incomeCategories: ["Starting Balances"] + (picked == nil ? ["Income"] : ["Paycheck"]),
			groups: [YnabCreatedGroup(name: "Everyday", categories: ["Groceries", "Dining", "Old envelope"])],
			dateProof: .proven(format: .yearMonthDay),
			dateSamples: [],
			dateOrderUsed: .yearMonthDay,
			symbol: "$",
			findings: [],
			findingCount: 0,
			paymentReview: [YnabPaymentReview(category: "Credit Card", months: [YnabMonthAmount(month: Month(year: 2026, month: 11), amount: 51_450)], total: 51_450)],
			paymentTotal: 51_450,
			paymentText: "You assigned $514.50 to card payment categories in YNAB. We don't have an envelope like that: a card purchase already comes out of its own envelope, and overspending on a card comes out of next month's To Budget.",
			refused: []
		)
	}

	private static func line(_ group: String, _ category: String, _ placement: YnabPlacement, noActivity: Bool = false, hiding: Set<YnabSource>) -> YnabCategoryLine {
		let source = YnabSource(group: group, category: category)
		return YnabCategoryLine(
			source: source, rows: noActivity ? 0 : 2, inPlan: true, placement: placement, paymentStructure: false, paymentProposal: false,
			groupIsPayments: false, noActivity: noActivity, hidden: hiding.contains(source)
		)
	}

	static func sidebar(_ request: YnabRequest) -> [SidebarGroup] {
		let kinds = Dictionary(uniqueKeysWithValues: request.accountTypes.map { ($0.account, $0.kind) })
		let placed = accounts.enumerated().compactMap { index, name in kinds[name].map { ($0.group, SidebarAccount(id: "ynab-\(index)", name: name, balance: 0)) } }
		return VeritasCore.AccountGroup.allCases.compactMap { group in
			let members = placed.filter { $0.0 == group }.map(\.1)
			return members.isEmpty ? nil : SidebarGroup(name: group.title, accounts: members, isLiability: group == .credit || group == .loans, isLoans: group == .loans)
		}
	}
}
#endif
