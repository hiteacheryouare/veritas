import Foundation
import Synchronization
import VeritasCore

/// The question being answered, so a tool that reads time words can check the
/// user's own words before it runs (AI-6.17).
final class AskedQuestion: Sendable {
	private let question = Mutex("")

	init() {}

	var text: String {
		get { question.withLock { $0 } }
		set { question.withLock { $0 = newValue } }
	}
}

/// AI-6.17: the model chooses what it passes as a period, so "over the
/// holidays last year" can arrive as "last year". A tool that reads time
/// words first asks the core whether the user's question holds a time the
/// period words don't read, and answers with the period hint, and no figure,
/// when it does.
struct PeriodGuardedTool: AssistantTool {
	static let timeArguments: Set<String> = ["period", "date", "year"]

	let tool: any AssistantTool
	let asked: AskedQuestion
	let queries: any ReadOnlyBudgetQueries

	var name: String { tool.name }
	var description: String { tool.description }
	var arguments: [AssistantToolArgument] { tool.arguments }

	func run(_ input: AssistantToolInput) async throws -> String {
		if case .refused(let hint) = try await queries.periodGuard(question: asked.text) {
			return hint
		}
		return try await tool.run(input)
	}

	static func guarding(_ tools: [any AssistantTool], asked: AskedQuestion, queries: any ReadOnlyBudgetQueries) -> [any AssistantTool] {
		tools.map { tool in
			tool.arguments.contains { timeArguments.contains($0.name) } ? PeriodGuardedTool(tool: tool, asked: asked, queries: queries) : tool
		}
	}
}
