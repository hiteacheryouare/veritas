import Foundation
import Synchronization
import VeritasCore

/// The question being answered, so a tool that reads time words can check the
/// user's own words before it runs (AI-6.17), and the answer can become the
/// period hint the moment one refuses.
final class AskedQuestion: Sendable {
	private struct State {
		var text = ""
		var refused: (@Sendable (String) -> Void)?
	}

	private let state = Mutex(State())

	init() {}

	var text: String { state.withLock { $0.text } }

	/// A new question, and what to do with the hint if a tool refuses it.
	func ask(_ question: String, refused: @escaping @Sendable (String) -> Void = { _ in }) {
		state.withLock { $0 = State(text: question, refused: refused) }
	}

	/// The first refusal ends the answer; later ones find it already ended.
	func refuse(with hint: String) {
		let refused = state.withLock { state in
			defer { state.refused = nil }
			return state.refused
		}
		refused?(hint)
	}
}

/// AI-6.17: the model chooses what it passes as a period, so "over the
/// holidays last year" can arrive as "last year". A tool that reads time
/// words first asks the core whether the user's question holds a time the
/// period words don't read. When it does, the answer is the period hint, and
/// no figure: the model doesn't get to reword it, or to keep trying periods.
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
			asked.refuse(with: hint)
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
