import Foundation
import Testing
import VeritasAIBridge
import VeritasCore
@testable import VeritasKit

/// AI-6.17 through the real core: a tool that reads time words checks the
/// user's own question first, whatever period the model passed.
@MainActor
struct AssistantPeriodGuardTests {
	static let hint = "Ask again with a period such as this month, so far this month, last month, this year, October 2026, 2026, or 2026-10-01 to 2026-10-15."

	@Test func aDroppedTimeWordAnswersWithTheHintAndNoFigure() async throws {
		try await RealBudget.with { budget in
			let context = AssistantContext(queries: try #require(budget.workspace.readOnlyQueries), format: budget.workspace.format, today: "2026-11-22")
			let asked = AskedQuestion()
			let tools = PeriodGuardedTool.guarding(AssistantTools.all(context), asked: asked, queries: context.queries)
			let spending = try #require(tools.first { $0.name == "spending" })
			let lastYear = AssistantToolInput(["period": .text("last year")])

			asked.ask("How much did I spend over the holidays last year?")
			#expect(try await spending.run(lastYear) == Self.hint, "the model passed only \"last year\"")
			asked.ask("How much did I spend last year?")
			#expect(try await spending.run(lastYear).hasPrefix("Spending, 2025:"))
		}
	}

	@Test func everyToolThatReadsTimeWordsIsGuardedAndNoOther() async throws {
		try await RealBudget.with { budget in
			let context = AssistantContext(queries: try #require(budget.workspace.readOnlyQueries), format: budget.workspace.format, today: "2026-11-22")
			let tools = PeriodGuardedTool.guarding(AssistantTools.all(context), asked: AskedQuestion(), queries: context.queries)
			let guarded = Set(tools.filter { $0 is PeriodGuardedTool }.map(\.name))
			let readsTime = Set(tools.filter { $0.arguments.contains { ["period", "date", "year"].contains($0.name) } }.map(\.name))
			#expect(guarded == readsTime)
			#expect(guarded.isSuperset(of: ["spending", "spendingByCategory", "categorySpending", "income", "netProfit", "cashFlow", "balanceSheet", "taxSummary"]))
			#expect(!guarded.contains("budgetHabits") && !guarded.contains("whatMoNeeAnswers"))
		}
	}

	@Test func aRefusalIsTheWholeAnswerWhateverTheModelDoesNext() async throws {
		for ending in [nil, "Provided 8,217 tokens, but the maximum allowed is 8,192."] {
			let queries = RecordingQueries(guard: .refused(hint: Self.hint))
			let context = AssistantContext(queries: queries, format: MoneyFormat(), today: "2026-11-22")
			let plugin = ScriptedPlugin(ending: ending)
			var answer = ""
			for try await partial in PluginAssistant(context: context, plugin: AssistantPlugin(loaded: plugin)).answer("How much did I spend over the holidays last year?") {
				answer = partial
			}
			#expect(answer == Self.hint, "the model's own wording, or its failure, never replaces the hint: \(ending ?? "a figure")")
			#expect(!queries.calls.contains("netProfitPeriod(first:last:)"), "the tool never read")
		}
	}
}

/// A model that passes only "last year", then gives a figure or fails.
final class ScriptedPlugin: NSObject, AIPluginEntry, @unchecked Sendable {
	let ending: String?

	init(ending: String?) {
		self.ending = ending
	}

	var availability: Int { AIPluginAvailability.available.rawValue }

	func conversation(instructions: String, tools: [[String: Any]], reader: any AIPluginReader) -> any AIPluginConversation {
		ScriptedConversation(reader: reader, ending: ending)
	}
}

final class ScriptedConversation: NSObject, AIPluginConversation, @unchecked Sendable {
	let reader: any AIPluginReader
	let ending: String?

	init(reader: any AIPluginReader, ending: String?) {
		self.reader = reader
		self.ending = ending
	}

	func respond(to question: String, partial: @escaping @Sendable (String) -> Void, finished: @escaping @Sendable (String?) -> Void) -> Progress {
		let ending = ending
		reader.read(tool: "spending", arguments: ["period": "last year"]) { _, _ in
			partial("Spending, 2025: 5,426.96")
			finished(ending)
		}
		return Progress(totalUnitCount: 1)
	}

	func reset() {}
}
