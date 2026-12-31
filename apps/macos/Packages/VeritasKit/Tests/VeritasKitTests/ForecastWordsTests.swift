import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

struct ForecastWordsTests {
	static let names = BudgetNames(
		payees: [],
		accounts: [AccountDetail(id: "checking", name: "Checking", offBudget: false, closed: false, groupId: nil, cleared: 0, uncleared: 0, total: 0, note: nil, lastReconciled: nil)],
		categoryGroups: [
			EnvelopeGroup(id: "g", name: "Everyday", isIncome: false, hidden: false, budgeted: 0, spent: 0, available: 0, envelopes: [
				EnvelopeRow(id: "groceries", name: "Groceries", hidden: false, budgeted: 0, spent: 0, available: 0, carryover: false, tone: .neutral, fill: 0, note: nil)
			]),
			EnvelopeGroup(id: "i", name: "Income", isIncome: true, hidden: false, budgeted: 0, spent: 0, available: 0, envelopes: [
				EnvelopeRow(id: "salary", name: "Salary", hidden: false, budgeted: 0, spent: 0, available: 0, carryover: false, tone: .neutral, fill: 0, note: nil)
			])
		]
	)

	let words = ForecastWords(names: Self.names, goals: [], format: MoneyFormat())
	let june = Month(year: 2027, month: 6)
	let december = Month(year: 2027, month: 12)

	/// design/system.md: a confirm's question is followed by one sentence of consequence.
	@Test func deletingAWhatIfSaysWhatGoesWithItAndThatUndoBringsItBack() {
		#expect(ForecastWords.deleteConsequence(events: 0) == "It has no events yet, and Undo brings it back.")
		#expect(ForecastWords.deleteConsequence(events: 1) == "Its event goes too, and Undo brings both back.")
		#expect(ForecastWords.deleteConsequence(events: 3) == "Its 3 events go too, and Undo brings it all back.")
	}

	@Test func aWhatIfsDifferenceReadsWithItsSign() {
		// v18, FC-3: the core's difference, signed; and nothing at all has no sign.
		#expect(words.difference(120_000) == "+$1,200.00")
		#expect(words.difference(-30_000) == "\u{2212}$300.00")
		#expect(words.difference(0) == "$0.00")
		#expect(words.difference(40) == "+$0.40")
	}

	@Test func eachKindReadsAsOneLine() {
		#expect(words.sentence(.oneTime(date: "2027-03-10", accountId: "checking", categoryId: "groceries", amount: -200_000))
			== "Groceries: \u{2212}$2,000.00 on March 10, 2027, Checking")
		#expect(words.sentence(.oneTime(date: "2027-03-10", accountId: "checking", categoryId: nil, amount: 50_000))
			== "+$500.00 on March 10, 2027, Checking")
		#expect(words.sentence(.recurring(start: "2027-06-01", endMonth: december, cadence: .everyMonths(count: 1), accountId: "checking", categoryId: "groceries", amount: -30_000))
			== "Groceries: \u{2212}$300.00 every month from June 1, 2027 through December 2027, Checking")
		#expect(words.sentence(.recurring(start: "2027-06-01", endMonth: nil, cadence: .everyWeeks(count: 2), accountId: "checking", categoryId: nil, amount: 120_000))
			== "+$1,200.00 every 2 weeks from June 1, 2027, Checking")
		#expect(words.sentence(.categoryPercent(categoryId: "groceries", percentBp: -1_000, startMonth: june, endMonth: nil))
			== "Groceries: \u{2212}10% from June 2027")
		#expect(words.sentence(.incomeChange(accountId: "checking", categoryId: nil, change: .percent(percentBp: 250), startMonth: june, endMonth: december))
			== "All income: +2.5% from June 2027 through December 2027, Checking")
		#expect(words.sentence(.incomeChange(accountId: "checking", categoryId: "salary", change: .amount(amount: 50_000), startMonth: june, endMonth: nil))
			== "Salary: +$500.00 a month from June 2027, Checking")
	}

	@MainActor @Test func aGoalContributionInYenReadsAtItsTrueAmount() {
		var goal = BudgetScreenTests.goal("laptop", state: .active, available: 0, target: 150_000)
		goal.name = "New laptop"
		let yen = MoneyFormat(currencySymbol: "¥", decimalPlaces: 0, hidesDecimals: true)
		let words = ForecastWords(names: Self.names, goals: [goal], format: yen)
		#expect(words.sentence(.goalContribution(goalId: "laptop", amount: 2_500_000, startMonth: june, endMonth: nil)) == "New laptop: +¥25,000 a month from June 2027")
		#expect(words.sentence(.oneTime(date: "2027-03-10", accountId: "checking", categoryId: nil, amount: -50_000)) == "\u{2212}¥500 on March 10, 2027, Checking")
	}

	@Test func somethingNoLongerInTheBudgetSaysSo() {
		#expect(words.sentence(.oneTime(date: "2027-03-10", accountId: "gone", categoryId: "gone", amount: -100)) == "Missing envelope: \u{2212}$1.00 on March 10, 2027, Missing account")
		#expect(words.sentence(.goalContribution(goalId: "gone", amount: 100, startMonth: june, endMonth: nil)) == "Missing goal: +$1.00 a month from June 2027")
	}

	@Test func aFlowReadsFromItsAccountAndIncomeReadsTheOtherWay() {
		let accounts = [ForecastAccount(accountId: "loan", name: "Car loan", offBudget: true, balance: 0)]
		func flow(_ kind: ForecastFlowKind, category: String?, counterpart: String? = nil, amount: Int64 = 0) -> ForecastFlow {
			ForecastFlow(date: "2026-12-01", dueNow: false, accountId: "checking", accountName: "Checking", amount: amount, kind: kind, counterpartAccountId: counterpart, categoryId: nil, categoryName: category, billId: nil, name: "", certainty: .known)
		}
		#expect(words.route(flow(.expense, category: "Rent"), accounts: accounts) == "Checking → Rent")
		#expect(words.route(flow(.income, category: "Salary"), accounts: accounts) == "Salary → Checking")
		#expect(words.route(flow(.transfer, category: nil, counterpart: "loan"), accounts: accounts) == "Checking → Car loan")
		#expect(words.route(flow(.transfer, category: nil, counterpart: "loan", amount: 5_000), accounts: accounts) == "Car loan → Checking")
		#expect(words.route(flow(.transfer, category: nil), accounts: accounts) == "Checking")
	}

	@Test func theBandIsTheCoresToTheCentAndAbsentWithNoHistory() {
		let banded = ForecastHorizon(months: 3, month: Month(year: 2027, month: 2), netWorth: 3_000_000, bandLow: 2_909_049, bandHigh: 3_048_000, accounts: [])
		#expect(words.band(banded) == "$29,090.49 to $30,480.00")
		let none = ForecastHorizon(months: 3, month: Month(year: 2027, month: 2), netWorth: 3_000_000, bandLow: nil, bandHigh: nil, accounts: [])
		#expect(words.band(none) == nil)
	}

	@Test func aShortfallNamesTheLoanTheDateAndTheAmount() {
		let item = ForecastShortfall(date: "2027-01-01", loanAccountId: "loan", loanName: "Mortgage", uncovered: 2_000)
		#expect(words.shortfall(item) == "Mortgage, January 1, 2027: the payment is $20.00 short of its interest and escrow, and the difference isn't recorded.")
	}

	@Test func aLoanCountedTwiceNamesItsBillAndWhatToChoose() {
		let named = LoanCountedTwice(loanAccountId: "car", loanName: "Car Loan", billId: "auto", billName: "Westfield Auto", filing: .bill, isSplit: false)
		let caption = "The forecast takes out both the payment in Loan Details and this bill. If the bill is this loan's payment, open it and set Pay to Car Loan."
		#expect(ForecastWords.countedTwice(named) == "Car Loan and Westfield Auto")
		#expect(ForecastWords.countedTwiceCaption(named) == caption)
		#expect(ForecastWords.countedTwiceSpoken(named) == "Car Loan and Westfield Auto may be counted twice. \(caption)")
		#expect(ForecastWords.openBillSpoken(named) == "Open Bill, Westfield Auto")
		let unnamed = LoanCountedTwice(loanAccountId: "car", loanName: "Car Loan", billId: "auto", billName: "", filing: .bill, isSplit: false)
		#expect(ForecastWords.countedTwice(unnamed) == "Car Loan and Unnamed bill")
		let scheduled = LoanCountedTwice(loanAccountId: "car", loanName: "Car Loan", billId: "auto", billName: "Auto", filing: .scheduled, isSplit: false)
		#expect(ForecastWords.countedTwiceCaption(scheduled) == "The forecast takes out both the payment in Loan Details and this scheduled transaction. If it's this loan's payment, open it, choose Move money and pick Car Loan under To.")
		#expect(ForecastWords.openBillSpoken(scheduled) == "Open Scheduled Transaction, Auto")
		for (filing, name) in [(BillFiling.bill, "bill"), (.scheduled, "scheduled transaction")] {
			let split = LoanCountedTwice(loanAccountId: "car", loanName: "Car Loan", billId: "auto", billName: "Auto", filing: filing, isSplit: true)
			#expect(ForecastWords.countedTwiceCaption(split) == "The forecast takes out both the payment in Loan Details and this \(name). If one of its lines is this loan's payment, open it and set that line to Car Loan.")
		}
	}

	@Test func detailsEndsWithWhatTheBandIsAndWhatIsLeftOut() {
		let estimate = "Past one month, the band is an estimate. Bills and paychecks count at their expected amounts, and a big cost with no bill can fall outside it."
		let leftOut = "Market returns, inflation and changes in what things are worth are left out unless a what-if adds them."
		for band in [ForecastBandMethod.residuals, .range] {
			#expect(ForecastWords.limits(band) == [estimate, leftOut])
			#expect(ForecastWords.limits(band, valuedAccounts: true) == [estimate, "Market returns and inflation are left out unless a what-if adds them."], "a valued account has its own note on value changes")
		}
		#expect(ForecastWords.limits(.noHistory) == [leftOut], "no band, so nothing about one")
	}

	@Test func onlyARangeMeasuredFromPastMissesIsCalledLikely() {
		#expect(ForecastWords.rangeLabel(.residuals) == "Likely range")
		#expect(ForecastWords.rangeLabel(.range) == "Rough range", "FC-4.3")
	}

	@Test func aPercentShowsInTheBudgetsDecimalSeparator() {
		#expect(words.percent(1_000) == "+10%")
		#expect(words.percent(-250) == "\u{2212}2.5%")
		#expect(ForecastWords(format: MoneyFormat(groupingSeparator: ".", decimalSeparator: ",")).percent(1_234) == "+12,34%")
		#expect(ForecastWords.percentDigits(5, decimalSeparator: ".") == "0.05")
		#expect(ForecastWords.percentDigits(-250, decimalSeparator: ",") == "2,5")
	}
}

struct ScenarioDraftTests {
	let today = "2026-11-19"

	@Test func everyKindRoundTripsThroughTheEditor() throws {
		let june = Month(year: 2027, month: 6)
		let changes: [ScenarioChange] = [
			.oneTime(date: "2027-03-10", accountId: "checking", categoryId: "groceries", amount: -200_000),
			.recurring(start: "2027-06-01", endMonth: Month(year: 2027, month: 12), cadence: .everyWeeks(count: 2), accountId: "checking", categoryId: nil, amount: 120_000),
			.categoryPercent(categoryId: "groceries", percentBp: -1_050, startMonth: june, endMonth: nil),
			.incomeChange(accountId: "checking", categoryId: nil, change: .percent(percentBp: 250), startMonth: june, endMonth: nil),
			.incomeChange(accountId: "checking", categoryId: "salary", change: .amount(amount: -50_000), startMonth: june, endMonth: june),
			.goalContribution(goalId: "laptop", amount: 25_000, startMonth: june, endMonth: nil)
		]
		let percents: [Int64?] = [nil, nil, 1_050, 250, nil, nil]
		for (change, percent) in zip(changes, percents) {
			let draft = ScenarioDraft(change, today: today)
			#expect(try draft.change(magnitude: draft.magnitude, percent: percent) == change, "\(change)")
		}
		#expect(ScenarioDraft(changes[2], today: today, decimalSeparator: ",").percentText == "10,5", "a percent opens in the budget's separator")
	}

	@Test func aMissingChoiceSaysWhatToChoose() throws {
		var draft = ScenarioDraft(today: today)
		#expect(throws: ScenarioDraft.Problem(message: "Choose an account.")) { try draft.change(magnitude: 100) }
		draft.accountID = "checking"
		#expect(try draft.change(magnitude: 100) == .oneTime(date: today, accountId: "checking", categoryId: nil, amount: -100), "money out by default")
		draft.kind = .categoryPercent
		#expect(throws: ScenarioDraft.Problem(message: "Choose an envelope.")) { try draft.change(magnitude: 0) }
		draft.categoryID = "groceries"
		#expect(throws: ScenarioDraft.Problem(message: "Enter a percent, such as 10 or 2.5.")) { try draft.change(magnitude: 0) }
		draft.kind = .goalContribution
		#expect(throws: ScenarioDraft.Problem(message: "Choose a goal.")) { try draft.change(magnitude: 100) }
	}

	@Test func aPercentOrAGoalNeedsNoAmountFieldOrDirectionForTheGoal() throws {
		var draft = ScenarioDraft(today: today)
		draft.kind = .incomeChange
		#expect(draft.usesAmountField)
		draft.incomeByPercent = true
		#expect(!draft.usesAmountField)
		draft.kind = .goalContribution
		draft.goalID = "laptop"
		#expect(draft.kind.isBudgetMove)
		#expect(try draft.change(magnitude: 2_500) == .goalContribution(goalId: "laptop", amount: 2_500, startMonth: Month(year: 2026, month: 11), endMonth: nil), "a contribution adds, whatever the direction left from another kind")
	}
}
