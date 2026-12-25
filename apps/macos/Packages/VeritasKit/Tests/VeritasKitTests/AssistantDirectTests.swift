import Foundation
import Testing
import VeritasAIBridge
import VeritasCore
@testable import VeritasKit

/// AI-15: the answers the core routes, from fixed core records (AI-15.10), and
/// through `PluginAssistant` with a model that must never be asked.
@MainActor
struct AssistantDirectTests {
	static let format = MoneyFormat()
	static let november = Month(year: 2026, month: 11)

	static func lines(_ text: String?) -> [String] { text?.components(separatedBy: "\n") ?? [] }

	static func envelope(_ name: String, available: Int64, tone: MoneyTone = .neutral, hidden: Bool = false) -> EnvelopeRow {
		EnvelopeRow(id: name, name: name, hidden: hidden, budgeted: 0, spent: 0, available: available, carryover: false, tone: tone, fill: 0, note: nil)
	}

	static func sheet(toBudget: Int64 = 42_500, tone: MoneyTone = .income, held: Int64 = 0, groups: [EnvelopeGroup] = [], notice: String? = nil) -> BudgetMonth {
		BudgetMonth(
			month: november, firstMonth: Month(year: 2025, month: 8), lastMonth: Month(year: 2026, month: 12),
			toBudget: toBudget, toBudgetTone: tone, income: 0, fromLastMonth: 0, overspentLastMonth: 0, budgeted: 0,
			forNextMonth: held, spent: 0, available: 0, groups: groups, oldScaleNotice: notice
		)
	}

	@Test func toBudgetLinesFollowTheCardsLabelAndSign() {
		let meaning = ToBudgetTool.meaning
		#expect(Self.lines(ToBudgetTool.text(Self.sheet(), format: Self.format)) == ["To Budget, November 2026: $425.00", meaning])
		#expect(Self.lines(ToBudgetTool.text(Self.sheet(toBudget: 32_500, held: 10_000), format: Self.format)) == [
			"To Budget, November 2026: $325.00", meaning, "Held for next month: $100.00"
		])
		#expect(Self.lines(ToBudgetTool.text(Self.sheet(toBudget: -5_000, tone: .overspent), format: Self.format)) == [
			"Overbudgeted, November 2026: \(Self.format.currency(-5_000))",
			"The budget stays Overbudgeted until you move budget from an envelope to cover it."
		])
		#expect(Self.format.currency(-5_000).hasSuffix("$50.00"), "signed, as the card prints it")
		#expect(Self.lines(ToBudgetTool.text(Self.sheet(toBudget: 0, tone: .neutral), format: Self.format)) == ["To Budget, November 2026: $0.00", meaning])
		#expect(Self.lines(ToBudgetTool.text(Self.sheet(notice: "Some amounts may be 100 times too large."), format: Self.format)).last == "Some amounts may be 100 times too large.")
	}

	@Test func overspentListsWhatTheBudgetScreenDrawsRedAndNothingHidden() {
		let everyday = EnvelopeGroup(id: "everyday", name: "Everyday", isIncome: false, hidden: false, budgeted: 0, spent: 0, available: 0, envelopes: [
			Self.envelope("Dining out", available: -3_500, tone: .overspent),
			Self.envelope("Gas", available: -1_200, tone: .overspent),
			Self.envelope("Groceries", available: 0),
			Self.envelope("Hobbies", available: -900, tone: .overspent, hidden: true),
			Self.envelope("Vacation", available: -2_000, tone: .overspent)
		])
		#expect(Self.lines(OverspentTool.text(Self.sheet(groups: [everyday]), format: Self.format)) == [
			"Overspent envelopes, November 2026:",
			"Dining out: available \(Self.format.currency(-3_500))",
			"Gas: available \(Self.format.currency(-1_200))",
			"Vacation: available \(Self.format.currency(-2_000))"
		])
		let onlyHidden = EnvelopeGroup(id: "fun", name: "Fun", isIncome: false, hidden: false, budgeted: 0, spent: 0, available: 0, envelopes: [
			Self.envelope("Hobbies", available: -900, tone: .overspent, hidden: true)
		])
		#expect(Self.lines(OverspentTool.text(Self.sheet(groups: [onlyHidden]), format: Self.format)) == [
			"No envelope is overspent in November 2026.", "Hidden envelopes aren't included."
		])
		let twins = [
			EnvelopeGroup(id: "a", name: "Home", isIncome: false, hidden: false, budgeted: 0, spent: 0, available: 0, envelopes: [Self.envelope("Repairs", available: -100, tone: .overspent)]),
			EnvelopeGroup(id: "b", name: "Car", isIncome: false, hidden: false, budgeted: 0, spent: 0, available: 0, envelopes: [Self.envelope("Repairs", available: -200, tone: .overspent)])
		]
		#expect(Self.lines(OverspentTool.text(Self.sheet(groups: twins), format: Self.format)).dropFirst() == [
			"Repairs in Home: available \(Self.format.currency(-100))",
			"Repairs in Car: available \(Self.format.currency(-200))"
		])
	}

	static func bill(_ name: String, _ date: String, _ amount: Int64?, kind: BillAmountKind? = .exact, status: BillStatus = .upcoming, flow: BillFlow = .out) -> UpcomingBill {
		UpcomingBill(billId: name, name: name, payeeName: nil, accountId: nil, amountKind: kind, date: date, scheduledAmount: amount, isIncome: flow == .in, flow: flow, autoPost: false, status: status, paidTodayCounts: true)
	}

	@Test func upcomingBillsLeaveOutIncomeAndPaidAndSayWhatIsMissed() {
		let upcoming = [
			Self.bill("Phone", "2026-11-18", -9_000, kind: .about, status: .missed),
			Self.bill("Rent", "2026-12-01", -120_000),
			Self.bill("Paycheck", "2026-12-04", 250_000, flow: .in),
			Self.bill("Water", "2026-12-05", -4_000, status: .paid),
			Self.bill("Gym", "2026-12-08", nil, kind: nil),
			Self.bill("Electric", "2026-12-10", -9_500, kind: .about),
			Self.bill("Insurance", "2027-01-02", -30_000)
		]
		let electric = BillDraft(
			name: "Electric", payeeId: nil, accountId: nil,
			amount: .between(low: -8_000, high: -11_000), date: .once(date: "2026-12-10"), categoryId: nil, autoPost: false
		)
		let bills = [
			BillSummary(
				id: "Electric", name: "Electric", payeeId: nil, payeeName: nil, accountId: nil, accountName: nil, categoryId: nil,
				scheduledAmount: -9_500, isIncome: false, flow: .out, autoPost: false, nextDate: "2026-12-10", state: .active, status: .upcoming,
				draft: electric, customRule: false, amountKind: .about
			)
		]
		#expect(Self.lines(UpcomingBillsTool.text(upcoming, bills: bills, today: "2026-11-22", format: Self.format)) == [
			"Unpaid bills due by December 22, 2026:",
			"Nov 18: Phone, about $90.00, missed",
			"Dec 1: Rent, $1,200.00",
			"Dec 8: Gym, amount not set",
			"Dec 10: Electric, $80.00 to $110.00",
			"Jan 2, 2027: Insurance, $300.00"
		])
		#expect(UpcomingBillsTool.text([], bills: [], today: "2026-11-22", format: Self.format) == "No unpaid bills are due by December 22, 2026.")
	}

	/// AI-15.5's worked example: the core's direction decides, never the sign.
	@Test func upcomingBillsListOnlyMoneyGoingOutWhicheverSideItWasSavedFrom() {
		let upcoming = [
			Self.bill("Rent", "2026-12-01", -120_000),
			Self.bill("Paycheck", "2026-12-04", 250_000, flow: .in),
			Self.bill("Visa payment", "2026-12-05", 41_200),
			Self.bill("Drawdown", "2026-12-08", 100_000, flow: .move),
			Self.bill("Market value", "2026-12-09", 50_000, flow: .move),
			Self.bill("Loan interest", "2026-12-10", -800, flow: .move)
		]
		#expect(Self.lines(UpcomingBillsTool.text(upcoming, bills: [], today: "2026-11-22", format: Self.format)) == [
			"Unpaid bills due by December 22, 2026:",
			"Dec 1: Rent, $1,200.00",
			"Dec 5: Visa payment, $412.00"
		])
	}

	@Test func affordIsTheEnvelopeThenToBudgetThenTheSentenceAndNeverTheirSum() async throws {
		let fun = EnvelopeGroup(id: "fun", name: "Fun", isIncome: false, hidden: false, budgeted: 10_000, spent: -2_500, available: 7_500, envelopes: [
			EnvelopeRow(id: "fun-money", name: "Fun Money", hidden: false, budgeted: 10_000, spent: -2_500, available: 7_500, carryover: false, tone: .available, fill: 0, note: nil)
		])
		let queries = DirectQueries(sheet: Self.sheet(groups: [fun]), route: .afford(name: "Fun Money"))
		let context = AssistantContext(queries: queries, format: Self.format, today: "2026-11-22")
		let answer = try await AssistantDirect.answer("Can I afford a $400 bike from Fun Money?", context: context)
		#expect(Self.lines(answer) == [
			"Budgeted for Fun Money, November 2026: $100.00",
			"Budget screen figures for November 2026: activity $25.00, available $75.00.",
			"To Budget, November 2026: $425.00",
			ToBudgetTool.meaning,
			AssistantDirect.afford
		])
		#expect(answer?.contains("400") == false && answer?.contains("500") == false, "the price is never read and nothing is added")
	}

	@Test func oneMonthOnlyAndNeverAMonthTheBudgetHasNot() async throws {
		let context = AssistantContext(queries: DirectQueries(sheet: Self.sheet(), route: .unrouted), format: Self.format, today: "2026-11-22")
		#expect(try await ToBudgetTool(context: context).call(period: "this year") == BudgetTool.oneMonth)
		#expect(try await ToBudgetTool(context: context).call(period: "March 2025") == "There are no budget figures for March 2025.")
		#expect(try await OverspentTool(context: context).call(period: "January 2027") == "There are no budget figures for January 2027.")
		#expect(try await BudgetTool(context: context).call(arguments: .init(name: "Groceries", period: "March 2025")) == "There are no budget figures for March 2025.", "an envelope's figures never come from a month nearby")
		let tracking = AssistantContext(queries: DirectQueries(sheet: Self.sheet(), route: .unrouted, readOnly: .trackingBudget), format: Self.format, today: "2026-11-22")
		#expect(try await ToBudgetTool(context: tracking).call(period: "") == "This is a tracking budget, so it has no To Budget figure.")
		#expect(try await OverspentTool(context: tracking).call(period: "") == "This is a tracking budget, so overspent envelopes aren't listed.")
	}

	@Test func aRoutedQuestionIsAnsweredWithoutTheModel() async throws {
		let plugin = RecordingPlugin()
		let queries = DirectQueries(sheet: Self.sheet(), route: .toBudget(period: ""))
		let assistant = PluginAssistant(context: AssistantContext(queries: queries, format: Self.format, today: "2026-11-22"), plugin: AssistantPlugin(loaded: plugin))
		var answer = ""
		for try await partial in assistant.answer("how much money is to be budgeted at this moment") {
			answer = partial
		}
		#expect(Self.lines(answer) == ["To Budget, November 2026: $425.00", ToBudgetTool.meaning])
		#expect(plugin.conversations.flatMap(\.questions).isEmpty, "the model is never asked")
	}

	@Test func theNewToolsAreModelToolsTooAndThePeriodOnesAreGuarded() {
		let context = AssistantContext(queries: DirectQueries(sheet: Self.sheet(), route: .unrouted), format: Self.format, today: "2026-11-22")
		let tools = PeriodGuardedTool.guarding(AssistantTools.all(context), asked: AskedQuestion(), queries: context.queries)
		let described = Dictionary(tools.map { ($0.name, $0) }) { first, _ in first }
		#expect(described["toBudget"]?.description == "To Budget, or Overbudgeted, for one month.")
		#expect(described["overspent"]?.description == "Envelopes with a negative available in one month.")
		#expect(described["upcomingBills"]?.description == "Unpaid bills due in the next 30 days.")
		#expect(described["toBudget"] is PeriodGuardedTool && described["overspent"] is PeriodGuardedTool)
		#expect(!(described["upcomingBills"] is PeriodGuardedTool))
	}
}

/// AI-15.8: only an answer with nothing behind it is replaced, and only when
/// it repeats the last one for a different question.
@MainActor
struct AssistantRepeatTests {
	static let clarify = "Could you clarify which envelope or group you are referring to for the budget?"

	@Test func theSameClarificationTwiceBecomesWhatMoNeeAnswers() {
		let repeats = RepeatGuard()
		#expect(repeats.shown(Self.clarify, for: "how much money is to be budgeted at this moment", grounded: false) == Self.clarify)
		#expect(repeats.shown(Self.clarify, for: "the free money that is unassigned. how much is there", grounded: false) == AssistantPrompt.unclear)
		#expect(AssistantPrompt.unclear.hasPrefix("I couldn't tell what you were asking. Mo Nee answers"))
	}

	@Test func figuresFromAToolAreNeverReplacedNorIsTheSameQuestionAskedAgain() {
		let repeats = RepeatGuard()
		_ = repeats.shown("Spending, October 2026: $10.00", for: "What did I spend in October?", grounded: true)
		#expect(repeats.shown("Spending, October 2026: $10.00", for: "How much went out last month?", grounded: true) == "Spending, October 2026: $10.00")
		_ = repeats.shown(Self.clarify, for: "What's up?", grounded: false)
		#expect(repeats.shown(Self.clarify, for: "what's up", grounded: false) == Self.clarify, "the same question, asked again")
	}

	@Test func throughTheAssistantAModelThatRepeatsItselfIsCaught() async throws {
		let plugin = RepeatingPlugin(reply: Self.clarify)
		let assistant = PluginAssistant(context: AssistantContext(queries: DirectQueries(sheet: AssistantDirectTests.sheet(), route: .unrouted), format: MoneyFormat(), today: "2026-11-22"), plugin: AssistantPlugin(loaded: plugin))
		var answers: [String] = []
		for question in ["How much is to be budgeted?", "The free money, how much?"] {
			var answer = ""
			for try await partial in assistant.answer(question) { answer = partial }
			answers.append(answer)
		}
		#expect(answers == [Self.clarify, AssistantPrompt.unclear])
		assistant.reset()
		var fresh = ""
		for try await partial in assistant.answer("How much is unassigned?") { fresh = partial }
		#expect(fresh == Self.clarify, "a new conversation has no last answer to repeat")
	}
}

/// Answers every question with the same words and calls no tool.
final class RepeatingPlugin: NSObject, AIPluginEntry, @unchecked Sendable {
	let reply: String
	init(reply: String) { self.reply = reply }
	var availability: Int { AIPluginAvailability.available.rawValue }
	func conversation(instructions: String, tools: [[String: Any]], reader: any AIPluginReader) -> any AIPluginConversation {
		RepeatingConversation(reply: reply)
	}
}

final class RepeatingConversation: NSObject, AIPluginConversation, @unchecked Sendable {
	let reply: String
	init(reply: String) { self.reply = reply }
	func respond(to question: String, partial: @escaping @Sendable (String) -> Void, finished: @escaping @Sendable (String?) -> Void) -> Progress {
		partial(reply)
		finished(nil)
		return Progress(totalUnitCount: 1)
	}
	func reset() {}
}

/// One budget month, a route and a read-only kind; every other read is unused.
struct DirectQueries: ReadOnlyBudgetQueries {
	struct Unused: Error {}

	var sheet: BudgetMonth
	var route: AssistantRoute
	var readOnly: ReadOnlyKind?

	func assistantRoute(question: String, today: String) async throws -> AssistantRoute { route }
	func readOnlyKind() async throws -> ReadOnlyKind? { readOnly }
	func budgetMonth(_ month: Month, today: String) async throws -> BudgetMonth { sheet }
	func netProfitPeriod(first: String, last: String) async throws -> NetProfitPeriod { throw Unused() }
	func budgetHabits(today: String) async throws -> BudgetHabits { throw Unused() }
	func adviceFigures(today: String) async throws -> AdviceFigures { throw Unused() }
	func spendingByCategory(first: String, last: String) async throws -> CategoryBreakdown { throw Unused() }
	func balanceSheet(asOf: String) async throws -> BalanceSheet { throw Unused() }
	func cashFlowStatement(first: String, last: String) async throws -> CashFlowColumn { throw Unused() }
	func accounts() async throws -> AccountList { throw Unused() }
	func goals(today: String) async throws -> GoalList { throw Unused() }
	func taxSummary(year: Int32) async throws -> TaxSummary { throw Unused() }
	func customReports() async throws -> [CustomReportItem] { throw Unused() }
	func customReport(_ id: String, today: String) async throws -> CustomReportView { throw Unused() }
}

/// AI-15 through the real core, on the synthetic budget: the battery Ryan's
/// questions started, each answered by the tool the core routes it to.
@MainActor
struct AssistantDirectOnRealBudgetTests {
	static let today = "2026-11-22"

	/// One envelope a person would name: shown, in an expense group, a name no
	/// other envelope shares, and no word the router reads as a cue.
	static func envelope(in sheet: BudgetMonth) throws -> String {
		let names = sheet.groups.filter { !$0.isIncome && !$0.hidden }.flatMap { $0.envelopes.filter { !$0.hidden }.map(\.name) }
		let cues: Set<String> = ["bill", "bills", "goal", "goals", "left", "money", "budget", "savings", "spending", "balance"]
		return try #require(names.first { name in
			names.filter { $0.lowercased() == name.lowercased() }.count == 1
				&& name.allSatisfy { $0.isLetter || $0 == " " }
				&& Set(name.lowercased().split(separator: " ").map(String.init)).isDisjoint(with: cues)
		})
	}

	@Test func theBatteryIsAnsweredFromTheCoreWithoutTheModel() async throws {
		try await RealBudget.with { budget in
			let before = try await budget.transactionRows()
			let context = AssistantContext(queries: try #require(budget.workspace.readOnlyQueries), format: budget.workspace.format, today: Self.today)
			let sheet = try await context.queries.budgetMonth(Month(year: 2026, month: 11), today: Self.today)
			let toBudget = "\(sheet.toBudgetTone == .overspent ? "Overbudgeted" : "To Budget"), November 2026: \(context.format.currency(sheet.toBudget))"
			let name = try Self.envelope(in: sheet)

			func first(_ question: String) async throws -> String? {
				try await AssistantDirect.answer(question, context: context)?.components(separatedBy: "\n").first
			}

			#expect(try await first("how much money is to be budgeted at this moment") == toBudget, "Ryan's first question")
			#expect(try await first("the free money that is unassigned. how much is there") == toBudget, "and his second")
			for question in ["How much do I have left to budget?", "What's ready to assign?", "Do I have any unallocated money?"] {
				#expect(try await first(question) == toBudget, "\(question)")
			}
			let overspent = try await first("What's overspent?")
			#expect(overspent == "Overspent envelopes, November 2026:" || overspent == "No envelope is overspent in November 2026.")
			#expect(try await first("How much did I spend on \(name) this month?")?.hasPrefix("Spending on \(name), November 2026: ") == true)
			#expect(try await first("How much is left in \(name)?")?.hasPrefix("Budgeted for \(name), November 2026: ") == true)
			#expect(try await first("What's my net worth?")?.hasPrefix("Balance sheet as of ") == true)
			#expect(try await first("How much money do I have?") == "Accounts and current balances")
			let goals = try await first("How are my goals doing?")
			#expect(goals == "Goals" || goals == "This budget has no goals.")
			let bills = try await first("What bills are coming up?")
			#expect(bills == "Unpaid bills due by December 22, 2026:" || bills == "No unpaid bills are due by December 22, 2026.")
			let afford = try #require(try await AssistantDirect.answer("Can I afford a new TV?", context: context))
			#expect(afford.hasPrefix(toBudget) && afford.hasSuffix(AssistantDirect.afford))
			for question in ["How can I save more?", "Am I overspending?", "How much did I spend last month?", "Where is my money going?"] {
				#expect(try await AssistantDirect.answer(question, context: context) == nil, "left to the model: \(question)")
			}
			#expect(try await budget.transactionRows() == before, "and nothing changed")
		}
	}
}
