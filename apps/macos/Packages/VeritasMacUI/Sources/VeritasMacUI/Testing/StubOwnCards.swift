#if DEBUG
import Foundation
import VeritasCore
import VeritasKit

/// Veritas's own cards for the stub household, whose Loan interest envelope
/// pays the car loan by transfer and has no kind until someone picks one.
struct StubOwnCards {
	static let today = 15
	static let unsorted = "interest"

	let kind: (String) -> CategoryKind?
	let bills: () -> BillsOverview
	let automations: () -> AutomationsOverview
	let goals: () -> [GoalSummary]

	func months(_ period: CardPeriod) -> [Month] {
		let november = StubDashboards.november
		return switch period {
		case .thisMonth: [november]
		case .month(let month): [month]
		case .lastMonths(let count): ReportPeriod(first: november.adding(months: 1 - Int(count)), last: november).months
		case .thisYear: ReportPeriod(first: Month(year: november.year, month: 1), last: november).months
		case .year(let year): ReportPeriod(first: Month(year: year, month: 1), last: Month(year: year, month: 12)).months
		}
	}

	func dates(_ period: CardPeriod) -> CardDates {
		let months = months(period)
		let before = earlier(months, period)
		let isRunning = months.last == StubDashboards.november
		return CardDates(
			first: months[0].firstDay, last: isRunning ? Self.day(months[months.count - 1]) : months[months.count - 1].lastDay,
			comparedFirst: before[0].firstDay, comparedLast: isRunning ? Self.day(before[before.count - 1]) : before[before.count - 1].lastDay
		)
	}

	func view(_ kind: WidgetKind, _ config: WidgetConfig) -> WidgetView? {
		let period = config.period ?? .thisMonth
		let shown = months(period), before = earlier(shown, period)
		return switch kind {
		case .moneyWent: .moneyWent(card: moneyWent(shown, before, dates(period)))
		case .netProfit: .netProfit(card: netProfit(shown, before, dates(period)))
		case .debtPaydown: .debtPaydown(card: debtPaydown(shown, before, dates(period)))
		case .bills: .billsMonth(card: billsMonth())
		case .goals: .goalsProgress(card: goalsProgress())
		default: nil
		}
	}

	func sorting(_ id: String) -> EnvelopeSorting {
		let name = StubReports.expenses.first { $0.id == id }?.name ?? id
		return EnvelopeSorting(name: name, kind: kind(id) ?? .expense, openGoal: false, paysOnlyLoans: id == Self.unsorted, purchases: id == Self.unsorted ? 0 : 6)
	}

	private struct Parts {
		var spending: [CardEnvelope]
		var unsorted: CardFigure
		var debt: CardFigure
		var savings: CardFigure
		var income: CardFigure

		var spent: CardFigure { spending.reduce(CardFigure(amount: 0, count: 0)) { CardFigure(amount: $0.amount + $1.figure.amount, count: $0.count + $1.figure.count) } }
		var total: CardFigure {
			CardFigure(amount: spent.amount + debt.amount + savings.amount, count: spent.count + debt.count + savings.count)
		}
	}

	private func parts(_ months: [Month]) -> Parts {
		let column = StubReports.column(months)
		let answer = kind(Self.unsorted)
		var spending = column.expenses.categories.map {
			CardEnvelope(categoryId: $0.categoryId, name: $0.name, openGoal: false, figure: CardFigure(amount: $0.total, count: $0.count))
		}
		var debt = CardFigure(amount: column.debtPaydown.total, count: column.debtPaydown.count)
		var savings = CardFigure(amount: column.savings.total, count: column.savings.count)
		let loan = spending.first { $0.categoryId == Self.unsorted }?.figure ?? CardFigure(amount: 0, count: 0)
		if answer == .debtPrincipal || answer == .savings {
			spending.removeAll { $0.categoryId == Self.unsorted }
			if answer == .savings {
				savings = CardFigure(amount: savings.amount + loan.amount, count: savings.count + loan.count)
			} else {
				debt = CardFigure(amount: debt.amount + loan.amount, count: debt.count + loan.count)
			}
		}
		return Parts(
			spending: spending.sorted { $0.figure.amount > $1.figure.amount }, unsorted: answer == nil ? loan : CardFigure(amount: 0, count: 0),
			debt: debt, savings: savings, income: CardFigure(amount: column.income.total, count: column.income.count)
		)
	}

	private func envelopes(_ figure: CardFigure) -> [CardEnvelope] {
		figure.count == 0 ? [] : [CardEnvelope(categoryId: Self.unsorted, name: "Loan interest", openGoal: false, figure: figure)]
	}

	private func moneyWent(_ shown: [Month], _ before: [Month], _ dates: CardDates) -> MoneyWentCard {
		let now = parts(shown), then = parts(before)
		return MoneyWentCard(
			dates: dates, change: change(now.total, then.total, dates), total: now.total, spending: now.spent, debtPaydown: now.debt, savings: now.savings,
			unreviewedOut: CardFigure(amount: 0, count: 0), unreviewedIn: CardFigure(amount: 0, count: 0),
			unsorted: now.unsorted, unsortedEnvelopes: envelopes(now.unsorted), onBudgetLoans: [], spendingByEnvelope: now.spending,
			debtByAccount: now.debt.count == 0 ? [] : [CardAccount(accountId: "carloan", name: "Car loan", deleted: false, figure: now.debt)],
			savingsByEnvelope: [CardEnvelope(categoryId: "savingsfund", name: "Savings", openGoal: false, figure: now.savings)],
			budgetMoves: [CardAccount(accountId: "visa", name: "Credit card", deleted: false, figure: CardFigure(amount: 62_410, count: 1))], empty: false, noTransactions: false
		)
	}

	private func netProfit(_ shown: [Month], _ before: [Month], _ dates: CardDates) -> NetProfitCard {
		let now = parts(shown), then = parts(before)
		let net = { (parts: Parts) in CardFigure(amount: parts.income.amount - parts.spent.amount, count: parts.income.count + parts.spent.count) }
		return NetProfitCard(
			dates: dates, change: change(net(now), net(then), dates), netProfit: net(now), income: now.income, expenses: now.spent,
			unsorted: now.unsorted, unsortedEnvelopes: envelopes(now.unsorted), empty: false, noTransactions: false
		)
	}

	private func debtPaydown(_ shown: [Month], _ before: [Month], _ dates: CardDates) -> DebtPaydownCard {
		let now = parts(shown), then = parts(before)
		let owed = StubReports.owed(shown[shown.count - 1])
		return DebtPaydownCard(
			dates: dates, change: change(now.debt, then.debt, dates), paydown: now.debt,
			accounts: [CardLoan(accountId: "carloan", name: "Car loan", deleted: false, paid: now.debt, samePayment: nil, chargedInAccount: false, addedInterest: CardFigure(amount: 0, count: 0))], accountsShown: 1, rest: nil,
			owed: owed, owedChange: owed - StubReports.owed(shown[0].adding(months: -1)), addedInterest: CardFigure(amount: 0, count: 0), unpaidInterest: nil, onBudgetLoans: [],
			uncounted: envelopes(now.unsorted).map { CardUncounted(accountId: "carloan", accountName: "Car loan", accountDeleted: false, envelope: $0) }, misfiled: [], empty: false
		)
	}

	private func billsMonth() -> BillsMonthCard {
		let overview = bills()
		let scheduled = automations()
		let cards: [BillCard] = overview.needsYou + overview.comingUp + scheduled.needsYou + scheduled.comingUp
		let outgoing = cards.filter { $0.flow == .out }
		return BillsMonthCard(
			month: overview.month, through: overview.through, leftToPay: overview.leftToPay, paid: overview.paid, missedCount: outgoing.reduce(0) { $0 + $1.missedCount },
			next: outgoing.min { $0.date < $1.date }, empty: false
		)
	}

	private func goalsProgress() -> GoalsProgressCard {
		let open = goals().filter { $0.state == .active || $0.state == .reached }
		let dated = open.filter { $0.pace != nil && $0.targetDate != nil }
		return GoalsProgressCard(goals: open, addedThisMonth: 38_500, dated: UInt32(dated.count), onTrack: UInt32(dated.count { $0.tone == .available }))
	}

	private func earlier(_ months: [Month], _ period: CardPeriod) -> [Month] {
		let back = switch period {
		case .thisYear, .year: 12
		default: months.count
		}
		return months.map { $0.adding(months: -back) }
	}

	private func change(_ now: CardFigure, _ before: CardFigure, _ dates: CardDates) -> CardChange? {
		guard let first = dates.comparedFirst, let last = dates.comparedLast else { return nil }
		return CardChange(amount: now.amount - before.amount, before: before, first: first, last: last)
	}

	private static func day(_ month: Month) -> String {
		String(format: "%04d-%02d-%02d", month.year, month.month, today)
	}
}
#endif
