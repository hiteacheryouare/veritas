import Foundation
import VeritasCore

/// docs/finance/assistant.md AI-10: the categories that ran over their
/// monthly budget in most of the last 3 complete months. The core read
/// `budgetHabits` computes every figure; this only formats them.
struct BudgetHabitsTool: AssistantTool {
	let context: AssistantContext
	var caveats = CaveatSwitch()
	let name = "budgetHabits"
	let description = "Envelopes over their monthly budget in most of the last 3 months."

	struct Arguments {}

	let arguments: [AssistantToolArgument] = []

	func run(_ input: AssistantToolInput) async throws -> String {
		try await call(arguments: Arguments())
	}

	func call(arguments: Arguments) async throws -> String {
		do {
			return HabitsText.text(try await context.queries.budgetHabits(today: context.today), format: context.format, withCaveats: caveats.isOn)
		} catch FfiError.Overflow {
			return AssistantOverflow.line
		}
	}
}

/// AI-11.4: what Mo Nee answers, for a question none of the other tools can.
/// The redirect comes back from a tool rather than sitting in the
/// instructions, where its example questions made the model open real
/// answers with it.
struct WhatMoNeeAnswersTool: AssistantTool {
	let name = "whatMoNeeAnswers"
	let description = "What Mo Nee can answer, for a question no other tool answers."
	let arguments: [AssistantToolArgument] = []

	func run(_ input: AssistantToolInput) async throws -> String {
		AssistantPrompt.redirect
	}
}

/// AI-10.9's lines for the core's `BudgetHabits`.
enum HabitsText {
	static let noHistory = "Budget habits: no complete month of history yet."
	static let basis = "Activity and budgeted are the Budget screen's figures for each month. Carryover is not counted."
	static let disclosure = "Hidden envelopes, goal envelopes and months with no budget aren't included."

	/// AI-11.7: `withCaveats` is true only for a question that asked how the
	/// figures are worked out or what is left out.
	static func text(_ habits: BudgetHabits, format: MoneyFormat, withCaveats: Bool = false) -> String {
		func amount(_ value: Int64) -> String { format.currency(value) }
		let range = habits.months.first.flatMap { first in habits.months.last.map { ReportPeriod(first: first, last: $0).title } } ?? ""
		switch habits.outcome {
		case .noHistory:
			return noHistory
		case .oneMonth:
			let month = habits.months.first.map(ReportPeriod.monthYear) ?? ""
			return "Budget habits: only 1 complete month of history (\(month)), so there is no pattern to report yet."
		case .noBudgets:
			return (["No envelope we can compare has a monthly budget in \(range), so there is nothing to compare."] + (withCaveats ? [disclosure] : [])).joined(separator: "\n")
		case .nothingOver(let largest):
			let names = labels(largest)
			return (["Budget habits, \(range): no envelope ran over its monthly budget in most months.", "Largest envelopes by average activity:"]
				+ largest.map { "\(names[$0.categoryId] ?? AssistantNames.line($0.name)): average activity \(amount($0.averageActivity)) a month against \(amount($0.averageBudgeted)) budgeted." }
				+ [disclosure] + (withCaveats ? [basis] : [])).joined(separator: "\n")
		case .over(let qualifying, let shown, let suggestion, let suggestionMonths):
			let names = labels(shown)
			var text = [qualifying == 1
				? "Budget habits, \(range): 1 envelope ran over its monthly budget in most months."
				: "Budget habits, \(range): \(qualifying) envelopes ran over their monthly budget in most months."]
			text += overLines(shown, format: format)
			if Int(qualifying) > shown.count { text.append("Showing the \(shown.count) largest of \(qualifying).") }
			if let top = shown.first {
				text.append(suggestionLine(name: names[top.categoryId] ?? AssistantNames.line(top.name), amount: suggestion, months: suggestionMonths, range: range, format: format))
			}
			if withCaveats { text += [basis, disclosure] }
			return text.joined(separator: "\n")
		}
	}

	/// AI-10.9 line 2, one per shown category.
	static func overLines(_ shown: [HabitsCategory], format: MoneyFormat) -> [String] {
		let names = labels(shown)
		return shown.map { category in
			"\(names[category.categoryId] ?? AssistantNames.line(category.name)): over in \(category.overMonths) of \(category.budgetedMonths) months. Average activity \(format.currency(category.averageActivity)) a month against \(format.currency(category.averageBudgeted)) budgeted, \(format.currency(category.overage)) a month over."
		}
	}

	/// AI-10.7.
	static func suggestionLine(name: String, amount: Int64, months: UInt32, range: String, format: MoneyFormat) -> String {
		"Bringing \(name) back to its monthly budget would free about \(format.currency(amount)) a month (average of \(months) budgeted months in \(range))."
	}

	/// AI-10.6: two shown categories of one name read "<name> in <group>".
	static func labels(_ categories: [HabitsCategory]) -> [String: String] {
		let keys = categories.map { AssistantNames.key($0.name) }
		return Dictionary(categories.enumerated().map { index, category in
			(category.categoryId, keys.filter { $0 == keys[index] }.count > 1 ? "\(AssistantNames.line(category.name)) in \(AssistantNames.line(category.groupName))" : AssistantNames.line(category.name))
		}) { first, _ in first }
	}
}
