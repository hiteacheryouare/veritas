import Testing
import VeritasCore
@testable import VeritasKit

/// The To Budget popover's words from the core's figures
/// (docs/finance/to-budget.md TB-1, TB-2, TB-3, TB-4, TB-8).
struct ToBudgetWordsTests {
	let format = MoneyFormat()

	func plan(_ fills: [ToBudgetFill], envelopes: UInt32, total: Int64, hidden: UInt32 = 0, skipped: [ToBudgetSkip] = [], block: ToBudgetBlock? = nil) -> ToBudgetPlanView {
		ToBudgetPlanView(block: block, fills: fills, envelopes: envelopes, total: total, hiddenLeftOut: hidden, skipped: skipped, requiresConfirm: false)
	}

	func fill(_ name: String, need: Int64, amount: Int64, reason: ToBudgetFillReason = .overspent, storedGoal: Int64? = nil) -> ToBudgetFill {
		ToBudgetFill(categoryId: name.lowercased(), name: name, reason: reason, goalId: nil, storedGoal: storedGoal, need: need, amount: amount)
	}

	@Test func tb_1_1_theLabelIsActualsOwn() {
		#expect(ToBudgetWords.label(.positive) == "To Budget:")
		#expect(ToBudgetWords.label(.zero) == "To Budget:")
		#expect(ToBudgetWords.label(.overbudgeted) == "Overbudgeted:")
	}

	@Test func tb_8_example_1_theSubtitleCountsEnvelopesOnceAndNamesTheHiddenOne() {
		let example1 = plan(
			[fill("Groceries", need: 12_000, amount: 12_000), fill("Gas", need: 3_000, amount: 3_000), fill("Insurance", need: 15_000, amount: 15_000, reason: .goalShortfall)],
			envelopes: 3, total: 30_000, hidden: 1
		)
		#expect(ToBudgetWords.subtitle(example1, counting: .envelopes, format: format) == "3 envelopes, $300.00")
		#expect(ToBudgetWords.notes(example1) == ["1 hidden envelope isn't included"])
		#expect(ToBudgetWords.result(assigned: 30_000, count: 3, counting: .envelopes, format: format) == "Assigned $300.00 to 3 envelopes")
		#expect(ToBudgetWords.result(assigned: 3_475, count: 1, counting: .envelopes, format: format) == "Assigned $34.75 to 1 envelope")
		#expect(ToBudgetWords.result(assigned: 10_000, count: 1, counting: .goals, format: format) == "Assigned $100.00 to 1 goal")
	}

	@Test func tb_1_3_aRowThatCantActSaysWhy() {
		let words = { (block: ToBudgetBlock) in ToBudgetWords.subtitle(self.plan([], envelopes: 0, total: 0, block: block), counting: .envelopes, format: self.format) }
		#expect(words(.zero) == "To Budget is $0.00")
		#expect(words(.overbudgeted(amount: 5_000)) == "Overbudgeted by $50.00 until you move budget from an envelope to cover it.")
		#expect(words(.nothingUnderfunded) == "Nothing is underfunded")
		#expect(words(.noGoalNeedsFunding) == "No active goal needs funding")
		#expect(words(.notCurrentMonth) == "You can fund goals in the current month only.", "TB-1.4, TB-8 example 8")
	}

	@Test func tb_2_3_aRowWithOnlyHiddenEnvelopesStillCountsThem() {
		let hiddenOnly = plan([], envelopes: 0, total: 0, hidden: 2, block: .nothingUnderfunded)
		#expect(ToBudgetWords.subtitle(hiddenOnly, counting: .envelopes, format: format) == "Nothing is underfunded")
		#expect(ToBudgetWords.notes(hiddenOnly) == ["2 hidden envelopes aren't included"])
	}

	@Test func tb_8_example_4_aGoalCutShortByToBudgetSaysOfWhat() {
		let laptop = fill("New laptop", need: 13_750, amount: 10_000, reason: .goalMonthly)
		#expect(ToBudgetWords.fill(laptop, format: format) == "$100.00 of $137.50")
		#expect(ToBudgetWords.fill(fill("Gas", need: 3_000, amount: 3_000), format: format) == "$30.00")
		let goals = plan([laptop], envelopes: 1, total: 10_000, skipped: [ToBudgetSkip(goalId: "someday", name: "Someday", reason: .noTargetDate)])
		#expect(ToBudgetWords.subtitle(goals, counting: .goals, format: format) == "1 goal, $100.00", "TB-4.5")
		#expect(ToBudgetWords.notes(goals) == ["1 goal skipped because it has no target date"], "TB-4.3")
	}

	@Test func tb_8_example_10_aGoalLineNamesTheStoredGoalAsItsSource() {
		let insurance = fill("Insurance", need: 15_000, amount: 15_000, reason: .goalShortfall, storedGoal: 20_000)
		#expect(ToBudgetWords.source(insurance, format: format) == "Goal of $200.00 from Actual's budget automations")
		#expect(ToBudgetWords.line(insurance, format: format) == "Insurance +$150.00, goal of $200.00 from Actual's budget automations")
		let gas = fill("Gas", need: 3_000, amount: 3_000)
		#expect(ToBudgetWords.source(gas, format: format) == nil, "an overspent line has no stored goal")
		#expect(ToBudgetWords.line(gas, format: format) == "Gas +$30.00")
		let short = fill("Insurance", need: 15_000, amount: 10_000, reason: .goalShortfall, storedGoal: 20_000)
		#expect(ToBudgetWords.line(short, format: format) == "Insurance +$100.00 of $150.00, goal of $200.00 from Actual's budget automations")
	}

	@Test func tb_5_holdSaysHowMuchAndResetSaysWhatComesBack() {
		let hold = ToBudgetHold(offered: true, block: nil, defaultAmount: 35_000, held: 20_000, autoHeld: 0, canReset: true, requiresConfirm: false)
		#expect(ToBudgetWords.hold(hold, format: format) == "Up to $350.00 into next month's To Budget")
		#expect(ToBudgetWords.reset(hold, format: format) == "$200.00 held goes back to To Budget")
	}
}
