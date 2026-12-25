import Foundation
import VeritasCore

/// AI-15.3: To Budget, or Overbudgeted, for one month.
struct ToBudgetTool: AssistantTool {
	let context: AssistantContext
	let name = "toBudget"
	let description = "To Budget, or Overbudgeted, for one month."
	let arguments = [AssistantArguments.period]

	static let meaning = "To Budget is money that's come into your budget but isn't in an envelope yet."
	static let overbudgeted = "The budget stays Overbudgeted until you move budget from an envelope to cover it."
	static let tracking = "This is a tracking budget, so it has no To Budget figure."

	func run(_ input: AssistantToolInput) async throws -> String {
		try await call(period: input.text("period"))
	}

	func call(period words: String) async throws -> String {
		if try await context.queries.readOnlyKind() == .trackingBudget { return Self.tracking }
		switch try await OneMonth.sheet(words, context: context) {
		case .refused(let line): return line
		case .sheet(let sheet): return Self.text(sheet, format: context.format)
		}
	}

	static func text(_ sheet: BudgetMonth, format: MoneyFormat) -> String {
		let month = ReportPeriod.monthYear(sheet.month)
		let over = sheet.toBudgetTone == .overspent
		var lines = [
			"\(over ? "Overbudgeted" : "To Budget"), \(month): \(format.currency(sheet.toBudget))",
			over ? overbudgeted : meaning
		]
		if sheet.forNextMonth > 0 { lines.append("Held for next month: \(format.currency(sheet.forNextMonth))") }
		if let notice = sheet.oldScaleNotice { lines.append(notice) }
		return lines.joined(separator: "\n")
	}
}

/// AI-15.4: the envelopes the Budget screen draws overspent in one month.
struct OverspentTool: AssistantTool {
	let context: AssistantContext
	let name = "overspent"
	let description = "Envelopes with a negative available in one month."
	let arguments = [AssistantArguments.period]

	static let hiddenLeftOut = "Hidden envelopes aren't included."
	static let tracking = "This is a tracking budget, so overspent envelopes aren't listed."

	func run(_ input: AssistantToolInput) async throws -> String {
		try await call(period: input.text("period"))
	}

	func call(period words: String) async throws -> String {
		if try await context.queries.readOnlyKind() == .trackingBudget { return Self.tracking }
		switch try await OneMonth.sheet(words, context: context) {
		case .refused(let line): return line
		case .sheet(let sheet): return Self.text(sheet, format: context.format)
		}
	}

	static func text(_ sheet: BudgetMonth, format: MoneyFormat) -> String {
		let month = ReportPeriod.monthYear(sheet.month)
		let shown = sheet.groups.filter { !$0.isIncome && !$0.hidden }
		let over = shown.flatMap { group in
			group.envelopes.filter { !$0.hidden && $0.tone == .overspent }.map { (group: group.name, envelope: $0) }
		}
		guard !over.isEmpty else { return "No envelope is overspent in \(month).\n\(hiddenLeftOut)" }
		let keys = over.map { AssistantNames.key($0.envelope.name) }
		var lines = ["Overspent envelopes, \(month):"]
		lines += over.enumerated().map { index, row in
			let name = AssistantNames.line(row.envelope.name)
			let label = keys.filter { $0 == keys[index] }.count > 1 ? "\(name) in \(AssistantNames.line(row.group))" : name
			return "\(label): available \(format.currency(row.envelope.available))"
		}
		return lines.joined(separator: "\n")
	}
}

/// AI-15.5: unpaid bills due in the next 30 days.
struct UpcomingBillsTool: AssistantTool {
	let context: AssistantContext
	let name = "upcomingBills"
	let description = "Unpaid bills due in the next 30 days."
	let arguments: [AssistantToolArgument] = []

	static let days = 30

	func run(_ input: AssistantToolInput) async throws -> String {
		try await call()
	}

	func call() async throws -> String {
		async let upcoming = context.queries.upcoming(days: UInt32(Self.days), today: context.today)
		async let bills = context.queries.bills(today: context.today)
		return Self.text(try await upcoming, bills: try await bills, today: context.today, format: context.format)
	}

	static func text(_ upcoming: [UpcomingBill], bills: [BillSummary], today: String, format: MoneyFormat) -> String {
		let through = dayAfter(today, days: days)
		let due = upcoming.filter { $0.flow == .out && $0.status != .paid && $0.status != .completed }
		guard !due.isEmpty else { return "No unpaid bills are due by \(through)." }
		let drafts = Dictionary(bills.map { ($0.id, $0) }) { first, _ in first }
		var lines = ["Unpaid bills due by \(through):"]
		lines += due.map { item in
			let name = AssistantNames.line(item.name ?? item.payeeName ?? "Bill")
			let line = "\(day(item.date, today: today)): \(name), \(amount(item, bill: drafts[item.billId], format: format))"
			return item.status == .missed ? "\(line), missed" : line
		}
		return lines.joined(separator: "\n")
	}

	static func amount(_ item: UpcomingBill, bill: BillSummary?, format: MoneyFormat) -> String {
		let amount: BillAmount? = bill?.draft?.amount ?? item.scheduledAmount.map { scheduled in
			item.amountKind == .exact ? .exact(amount: scheduled) : .about(amount: scheduled)
		}
		guard let amount else { return "amount not set" }
		return switch amount.magnitudes {
		case .exact(let value): format.currency(value)
		case .about(let value): "about \(format.currency(value))"
		case .between(let low, let high): "\(format.currency(low)) to \(format.currency(high))"
		}
	}

	/// "Nov 18", or "Nov 18, 2027" outside today's year.
	static func day(_ date: String, today: String) -> String {
		guard let value = CivilDate.date(date), let now = CivilDate.date(today) else { return date }
		let calendar = Calendar.current.civil
		let sameYear = calendar.component(.year, from: value) == calendar.component(.year, from: now)
		return sameYear ? value.formatted(.dateTime.month(.abbreviated).day()) : value.formatted(.dateTime.month(.abbreviated).day().year())
	}

	/// The last day `upcoming(days:)` reads, as "December 22, 2026".
	static func dayAfter(_ today: String, days: Int) -> String {
		guard let now = CivilDate.date(today), let end = Calendar.current.civil.date(byAdding: .day, value: days, to: now) else { return today }
		return end.formatted(.dateTime.month(.wide).day().year())
	}
}

/// The one Budget screen month a To Budget or overspent question asks about.
enum OneMonth {
	enum Read {
		case sheet(BudgetMonth)
		case refused(String)
	}

	static func noFigures(_ month: Month) -> String {
		"There are no budget figures for \(ReportPeriod.monthYear(month))."
	}

	static func sheet(_ words: String, context: AssistantContext) async throws -> Read {
		let resolved = try resolvePeriod(text: words, today: context.today)
		guard let period = resolved.period else { return .refused(resolved.hint) }
		guard period.firstMonth == period.lastMonth else { return .refused(BudgetTool.oneMonth) }
		let sheet = try await context.queries.budgetMonth(period.firstMonth, today: context.today)
		guard sheet.firstMonth <= period.firstMonth, period.firstMonth <= sheet.lastMonth else { return .refused(noFigures(period.firstMonth)) }
		return .sheet(sheet)
	}
}

/// AI-15: the answer to a question the core routed, as the tool's text with
/// no model. Nil when the core leaves the question to the model.
enum AssistantDirect {
	static let afford = "Those are this month's figures from your budget, and whether to buy it is your call."

	static func answer(_ question: String, context: AssistantContext) async throws -> String? {
		let route = try await context.queries.assistantRoute(question: question, today: context.today)
		do {
			return try await answer(route, context: context)
		} catch FfiError.Overflow {
			return AssistantOverflow.line
		}
	}

	static func answer(_ route: AssistantRoute, context: AssistantContext) async throws -> String? {
		switch route {
		case .unrouted:
			return nil
		case .toBudget(let period):
			return try await ToBudgetTool(context: context).call(period: period)
		case .overspent(let period):
			return try await OverspentTool(context: context).call(period: period)
		case .envelope(let name, let period):
			return try await BudgetTool(context: context).call(arguments: .init(name: name, period: period))
		case .spending(let name, let period):
			return try await CategorySpendingTool(context: context).call(arguments: .init(name: name, period: period))
		case .upcomingBills:
			return try await UpcomingBillsTool(context: context).call()
		case .goals:
			return try await GoalsTool(context: context).call(arguments: .init())
		case .netWorth(let date):
			return try await BalanceSheetTool(context: context).call(arguments: .init(date: date))
		case .balances:
			return try await AccountsTool(context: context).call(arguments: .init())
		case .afford(let name):
			var parts: [String] = []
			if let name { parts.append(try await BudgetTool(context: context).call(arguments: .init(name: name, period: ""))) }
			parts.append(try await ToBudgetTool(context: context).call(period: ""))
			parts.append(afford)
			return parts.joined(separator: "\n")
		}
	}
}
