import Foundation
import Testing
import VeritasAIBridge
import VeritasCore
@testable import VeritasKit

/// docs/finance/assistant.md AI-13.8, AI-14.3, AI-14.4, AI-14.10 and AI-14.11.
/// The figures themselves are tested in Rust (veritas-ffi assistant.rs); these
/// check the words around them and what the model receives.
@MainActor
struct AssistantAdviceTests {
	static let window = [Month(year: 2026, month: 8), Month(year: 2026, month: 9), Month(year: 2026, month: 10)]

	static func room(_ name: String, under: UInt32 = 3, of months: UInt32 = 3, activity: Int64, budgeted: Int64, available: Int64) -> RoomCategory {
		RoomCategory(categoryId: name.lowercased(), name: name, groupName: "Everyday", budgetedMonths: months, underMonths: under, averageActivity: activity, averageBudgeted: budgeted, room: budgeted - activity, available: available)
	}

	static let funFund = room("Fun Fund", activity: 9_463, budgeted: 21_731, available: 36_804)
	static let coffee = room("Coffee", activity: 2_500, budgeted: 6_000, available: 10_500)
	static let dining = HabitsCategory(categoryId: "dining", name: "Dining", groupName: "Everyday", budgetedMonths: 3, overMonths: 3, averageActivity: 41_250, averageBudgeted: 30_000, overage: 11_250)

	static func figures(room: RoomOutcome, habits: HabitsOutcome, months: [Month] = window) -> AdviceFigures {
		AdviceFigures(room: BudgetRoom(months: months, outcome: room), habits: BudgetHabits(months: months, outcome: habits))
	}

	static let scenarioR = figures(
		room: .room(qualifying: 2, shown: [funFund, coffee], together: 15_768),
		habits: .over(qualifying: 1, shown: [dining], suggestion: 11_250, suggestionMonths: 3)
	)

	static let caveat1 = "Activity and budgeted are the Budget screen's figures for each month. Room does not count carryover. Available is the Budget screen's figure at the end of October 2026."
	static let caveat2 = "Hidden categories, goal categories and months with no budget aren't included. A category is left out of Room when any month ran over budget or had no activity, or when its room is under a quarter of its budget or under 1% of the total of the monthly budgets."

	func block(_ figures: AdviceFigures) -> [String] {
		AdviceBlock.text(figures, format: MoneyFormat()).components(separatedBy: "\n")
	}

	@Test func scenarioRsBlockIsAI14_11CharacterForCharacter() {
		#expect(block(Self.scenarioR) == [
			"Figures from the budget",
			"Months: August to October 2026, the last 3 complete months. Figures are averages a month over those months.",
			"Room:",
			"- Fun Fund: under in 3 of 3 months. Average activity $94.63 a month against $217.31 budgeted, $122.68 a month of room. Available at the end of October 2026: $368.04.",
			"- Coffee: under in 3 of 3 months. Average activity $25.00 a month against $60.00 budgeted, $35.00 a month of room. Available at the end of October 2026: $105.00.",
			"Together, the 2 shown: $157.68 a month of room.",
			"Over budget:",
			"- Dining: over in 3 of 3 months. Average activity $412.50 a month against $300.00 budgeted, $112.50 a month over.",
			"Bringing Dining back to its monthly budget would free about $112.50 a month (average of 3 budgeted months in August to October 2026).",
			"Only if asked how these are worked out or what is left out:",
			Self.caveat1,
			Self.caveat2
		])
	}

	@Test func theBlocksShortFormsFollowAI14_4() {
		let asked = "Only if asked how these are worked out or what is left out:"
		let months = "Months: August to October 2026, the last 3 complete months. Figures are averages a month over those months."
		#expect(block(Self.figures(room: .oneMonth, habits: .oneMonth, months: [Self.window[2]])) == [
			"Figures from the budget",
			"Months: only 1 complete month of history (October 2026), so there is no pattern to report yet."
		])
		#expect(block(Self.figures(room: .noHistory, habits: .noHistory, months: [])) == [
			"Figures from the budget",
			"Months: no complete month of history yet."
		])
		#expect(block(Self.figures(room: .noBudgets, habits: .noBudgets)) == [
			"Figures from the budget", months,
			"No category has a monthly budget in August to October 2026, so there is nothing to compare.",
			asked, Self.caveat2
		])
		#expect(block(Self.figures(room: .noRoom, habits: .nothingOver(largest: [Self.dining]))) == [
			"Figures from the budget", months, "Room: none.", "Over budget: none.", asked, Self.caveat1, Self.caveat2
		])
		let overOnly = block(Self.figures(room: .noRoom, habits: .over(qualifying: 4, shown: [Self.dining], suggestion: 11_250, suggestionMonths: 3)))
		#expect(overOnly[2] == "Room: none.")
		#expect(overOnly.contains("Showing the 1 largest of 4."))
	}

	@Test func theRoomToolReturnsAI13_8sLines() async throws {
		let queries = CannedQueries(advice: Self.scenarioR)
		let context = AssistantContext(queries: queries, format: MoneyFormat(), today: "2026-11-22")
		let lines = try await BudgetRoomTool(context: context).run(AssistantToolInput([:])).components(separatedBy: "\n")
		#expect(lines.first == "Budget room, August to October 2026: 2 categories ran steadily under their monthly budget.")
		#expect(lines[3] == "Together, the 2 shown: $157.68 a month of room.")
		#expect(lines[4] == Self.caveat1)
		#expect(lines[5] == "Hidden categories, goal categories and months with no budget aren't included. A category is left out of this list when any month ran over budget or had no activity, or when its room is under a quarter of its budget or under 1% of the total of the monthly budgets.")
		#expect(lines.count == 6)
	}

	@Test func anOverflowIsTheAI1_7LineInTheToolsAndNeverAFigure() async throws {
		let queries = CannedQueries(adviceError: FfiError.Overflow)
		let context = AssistantContext(queries: queries, format: MoneyFormat(), today: "2026-11-22")
		let line = "These figures are too large to add up exactly, so there is no figure to give."
		#expect(try await BudgetRoomTool(context: context).run(AssistantToolInput([:])) == line)
	}

	// AI-14.3's intent table, through the assistant

	@Test func anAdviceQuestionCarriesTheBlockThenABlankLineThenItself() async throws {
		let recorder = RecordingPlugin()
		let assistant = Self.assistant(recorder, advice: Self.scenarioR)
		for question in ["How can I improve my saving habits?", "Where can I cut back?", "How am I doing with my budget?"] {
			_ = try await Self.drain(assistant.answer(question))
			let prompt = try #require(recorder.conversations.last?.questions.last)
			#expect(prompt == AdviceBlock.text(Self.scenarioR, format: MoneyFormat()) + "\n\n" + question)
			#expect(prompt.hasPrefix("Figures from the budget\n"))
		}
	}

	@Test func aLookupGoesToTheModelAsItIsWithNoBlock() async throws {
		let recorder = RecordingPlugin()
		let assistant = Self.assistant(recorder, advice: Self.scenarioR)
		for question in ["Which categories ran over budget lately?", "How can I invest my money?", "Is my budget realistic?", "How much did I save last month?"] {
			_ = try await Self.drain(assistant.answer(question))
			#expect(recorder.conversations.last?.questions.last == question)
		}
	}

	@Test func theInstructionsAreTheSameForALookupAndAnAdviceQuestion() async throws {
		let recorder = RecordingPlugin()
		let assistant = Self.assistant(recorder, advice: Self.scenarioR)
		_ = try await Self.drain(assistant.answer("Where can I cut back?"))
		_ = try await Self.drain(assistant.answer("How much did I spend last month?"))
		#expect(recorder.conversations.count == 1, "one conversation, one set of instructions")
		let instructions = try #require(recorder.conversations.first?.instructions)
		for sentence in AssistantRulesTests.pinnedSentences { #expect(instructions.contains(sentence)) }
	}

	@Test func anOverflowingBlockShowsTheLineAndNeverCallsTheModel() async throws {
		let recorder = RecordingPlugin()
		let queries = CannedQueries(adviceError: FfiError.Overflow)
		let assistant = PluginAssistant(context: AssistantContext(queries: queries, format: MoneyFormat(), today: "2026-11-22"), plugin: AssistantPlugin(loaded: recorder))
		let answers = try await Self.drain(assistant.answer("How can I save more?"))
		#expect(answers.last == "These figures are too large to add up exactly, so there is no figure to give.")
		#expect(recorder.conversations.last?.questions.isEmpty == true)
	}

	@Test func anotherFailureReachesThePanelInTheCoresWords() async throws {
		let recorder = RecordingPlugin()
		let queries = CannedQueries(adviceError: FfiError.Cancelled)
		let assistant = PluginAssistant(context: AssistantContext(queries: queries, format: MoneyFormat(), today: "2026-11-22"), plugin: AssistantPlugin(loaded: recorder))
		await #expect(throws: AssistantFailure.self) { _ = try await Self.drain(assistant.answer("How can I save more?")) }
		#expect(recorder.conversations.last?.questions.isEmpty == true)
	}

	static func assistant(_ recorder: RecordingPlugin, advice: AdviceFigures) -> PluginAssistant {
		let queries = CannedQueries(advice: advice)
		return PluginAssistant(context: AssistantContext(queries: queries, format: MoneyFormat(), today: "2026-11-22"), plugin: AssistantPlugin(loaded: recorder))
	}

	static func drain(_ stream: AsyncThrowingStream<String, any Error>) async throws -> [String] {
		var parts: [String] = []
		for try await part in stream { parts.append(part) }
		return parts
	}
}

/// Stands in for the plug-in and records what the model is sent.
final class RecordingPlugin: NSObject, AIPluginEntry, @unchecked Sendable {
	private(set) var conversations: [RecordingConversation] = []
	var availability: Int { AIPluginAvailability.available.rawValue }

	func conversation(instructions: String, tools: [[String: Any]], reader: any AIPluginReader) -> any AIPluginConversation {
		let conversation = RecordingConversation(instructions: instructions)
		conversations.append(conversation)
		return conversation
	}
}

final class RecordingConversation: NSObject, AIPluginConversation, @unchecked Sendable {
	let instructions: String
	private(set) var questions: [String] = []

	init(instructions: String) {
		self.instructions = instructions
	}

	func respond(to question: String, partial: @escaping @Sendable (String) -> Void, finished: @escaping @Sendable (String?) -> Void) -> Progress {
		questions.append(question)
		partial("Answer")
		finished(nil)
		return Progress(totalUnitCount: 1)
	}

	func reset() {}
}
