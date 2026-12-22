import Foundation
import Synchronization
import VeritasCore

/// docs/finance/assistant.md AI-13: the categories that ran steadily under
/// their monthly budget. The core read computes every figure; this only
/// formats them.
struct BudgetRoomTool: AssistantTool {
	let context: AssistantContext
	var caveats = CaveatSwitch()
	let name = "budgetRoom"
	let description = "Envelopes that ran steadily under their monthly budget in the last 3 months."
	let arguments: [AssistantToolArgument] = []

	func run(_ input: AssistantToolInput) async throws -> String {
		do {
			let room = try await context.queries.adviceFigures(today: context.today).room
			return RoomText.text(room, format: context.format, withCaveats: caveats.isOn)
		} catch FfiError.Overflow {
			return AssistantOverflow.line
		}
	}
}

/// AI-11.7: whether this question asked how the figures are worked out or
/// what is left out. The core decides from the question's own words, so the
/// model never picks it. The assistant sets it as each question starts.
final class CaveatSwitch: Sendable {
	private let state = Mutex(false)

	var isOn: Bool { state.withLock { $0 } }

	func set(_ on: Bool) { state.withLock { $0 = on } }
}

/// AI-1.7: the whole answer when a core sum overflows.
enum AssistantOverflow {
	static let line = "These figures are too large to add up exactly, so there is no figure to give."
}

/// AI-13.8's lines for the core's `BudgetRoom`.
enum RoomText {
	static let basis = "Activity and budgeted are the Budget screen's figures for each month. Room does not count carryover. Available is the Budget screen's figure at the end of"
	/// The scope of an absence (AI-11.7 item 3): it stays when no caveat was asked for.
	static let scope = "Hidden envelopes, goal envelopes and months with no budget aren't included."
	static let disclosure = "\(scope) An envelope is left out of this list when any month ran over budget or had no activity, or when its room is under a quarter of its budget or under 1% of the total of the monthly budgets."

	static func text(_ room: BudgetRoom, format: MoneyFormat, withCaveats: Bool = false) -> String {
		let range = rangeTitle(room.months)
		let month = room.months.last.map(ReportPeriod.monthYear) ?? ""
		switch room.outcome {
		case .noHistory:
			return "Budget room: no complete month of history yet."
		case .oneMonth:
			return "Budget room: only 1 complete month of history (\(room.months.first.map(ReportPeriod.monthYear) ?? "")), so there is no pattern to report yet."
		case .noBudgets:
			return (["No envelope we can compare has a monthly budget in \(range), so there is nothing to compare."] + (withCaveats ? [disclosure] : [])).joined(separator: "\n")
		case .noRoom:
			let first = "Budget room, \(range): no envelope ran steadily under its monthly budget."
			return (withCaveats ? [first, "\(basis) \(month).", disclosure] : [first, scope]).joined(separator: "\n")
		case .room(let qualifying, let shown, let together):
			var lines = [qualifying == 1
				? "Budget room, \(range): 1 envelope ran steadily under its monthly budget."
				: "Budget room, \(range): \(qualifying) envelopes ran steadily under their monthly budget."]
			lines += categoryLines(shown, month: month, format: format)
			lines += tail(qualifying: qualifying, shown: shown.count, together: together, format: format)
			if withCaveats { lines += ["\(basis) \(month).", disclosure] }
			return lines.joined(separator: "\n")
		}
	}

	static func rangeTitle(_ months: [Month]) -> String {
		months.first.flatMap { first in months.last.map { ReportPeriod(first: first, last: $0).title } } ?? ""
	}

	/// AI-13.8 line 2, one per shown category.
	static func categoryLines(_ shown: [RoomCategory], month: String, format: MoneyFormat) -> [String] {
		let names = labels(shown)
		return shown.map { category in
			"\(names[category.categoryId] ?? AssistantNames.line(category.name)): under in \(category.underMonths) of \(category.budgetedMonths) months. Average activity \(format.currency(category.averageActivity)) a month against \(format.currency(category.averageBudgeted)) budgeted, \(format.currency(category.room)) a month of room. Available at the end of \(month): \(format.currency(category.available))."
		}
	}

	/// AI-13.8 lines 3 and 4.
	static func tail(qualifying: UInt32, shown: Int, together: Int64, format: MoneyFormat) -> [String] {
		var lines: [String] = []
		if Int(qualifying) > shown { lines.append("Showing the \(shown) largest of \(qualifying).") }
		if shown >= 2 { lines.append("Together, the \(shown) shown: \(format.currency(together)) a month of room.") }
		return lines
	}

	/// AI-13.6: two shown categories of one name read "<name> in <group>".
	static func labels(_ categories: [RoomCategory]) -> [String: String] {
		let keys = categories.map { AssistantNames.key($0.name) }
		return Dictionary(categories.enumerated().map { index, category in
			(category.categoryId, keys.filter { $0 == keys[index] }.count > 1 ? "\(AssistantNames.line(category.name)) in \(AssistantNames.line(category.groupName))" : AssistantNames.line(category.name))
		}) { first, _ in first }
	}
}

/// AI-14.4: the facts an advice question carries to the model, ahead of the
/// question. It is a tool result for this question, and the user never sees it.
enum AdviceBlock {
	static let heading = "Figures from the budget"
	static let askedHeading = "How these are worked out and what is left out:"
	static let disclosure = "Hidden envelopes, goal envelopes and months with no budget aren't included. An envelope is left out of Room when any month ran over budget or had no activity, or when its room is under a quarter of its budget or under 1% of the total of the monthly budgets."

	static func text(_ figures: AdviceFigures, format: MoneyFormat, withCaveats: Bool = false) -> String {
		let months = figures.room.months
		let range = RoomText.rangeTitle(months)
		var lines = [heading]
		switch figures.room.outcome {
		case .noHistory:
			return (lines + ["Months: no complete month of history yet."]).joined(separator: "\n")
		case .oneMonth:
			return (lines + ["Months: only 1 complete month of history (\(months.first.map(ReportPeriod.monthYear) ?? "")), so there is no pattern to report yet."]).joined(separator: "\n")
		default:
			lines.append("Months: \(range), the last \(months.count) complete months. Figures are averages a month over those months.")
		}
		let month = months.last.map(ReportPeriod.monthYear) ?? ""
		if case .noBudgets = figures.room.outcome {
			lines.append("No envelope we can compare has a monthly budget in \(range), so there is nothing to compare.")
			return (lines + (withCaveats ? caveatLines(month: month) : [])).joined(separator: "\n")
		}
		if case .room(let qualifying, let shown, let together) = figures.room.outcome {
			lines.append("Room:")
			lines += RoomText.categoryLines(shown, month: month, format: format).map { "- \($0)" }
			lines += RoomText.tail(qualifying: qualifying, shown: shown.count, together: together, format: format)
		} else {
			lines.append("Room: none.")
		}
		if case .over(let qualifying, let shown, let suggestion, let suggestionMonths) = figures.habits.outcome {
			lines.append("Over budget:")
			lines += HabitsText.overLines(shown, format: format).map { "- \($0)" }
			if Int(qualifying) > shown.count { lines.append("Showing the \(shown.count) largest of \(qualifying).") }
			if let top = shown.first {
				lines.append(HabitsText.suggestionLine(name: HabitsText.labels(shown)[top.categoryId] ?? AssistantNames.line(top.name), amount: suggestion, months: suggestionMonths, range: range, format: format))
			}
		} else {
			lines.append("Over budget: none.")
		}
		if withCaveats {
			lines += caveatLines(month: month)
		} else if lines.contains("Room: none.") || lines.contains("Over budget: none.") {
			lines.append(RoomText.scope)
		}
		return lines.joined(separator: "\n")
	}

	/// AI-14.4 lines 7 to 9, only for a question that asked (AI-11.7).
	static func caveatLines(month: String) -> [String] {
		[askedHeading, "\(RoomText.basis) \(month).", disclosure]
	}

	/// The block, a blank line, then the question unchanged.
	static func prompt(_ block: String, question: String) -> String {
		"\(block)\n\n\(question)"
	}
}
