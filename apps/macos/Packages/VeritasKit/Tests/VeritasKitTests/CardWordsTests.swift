import CoreGraphics
import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// ST-10.10's words for the v14 cards, and the filter editor's choices.
struct CardWordsTests {
	@Test func aDateBesideAFigureIsNeverTheCoresOwn() {
		#expect(CardWords.shortDay("2026-12-03") == DatePreferences.text(civil: "2026-12-03"))
		#expect(CardWords.shortDay("2026-12") == "Dec 2026")
	}

	@Test func groupAccountsNodeIsAllAccountsNeverIncome() {
		// Fred: with Group accounts on, the single account node is "All accounts".
		#expect(CardWords.sankey(.allAccounts) == "All accounts")
		#expect(CardWords.sankey(.hidden) == nil, "a spacer node is never drawn")
		#expect(CardWords.sankey(.name(name: "Gifts")) == "Gifts")
		#expect(CardWords.sankey(.other) == "Other")
		#expect(CardWords.sankey(.fromMonth(month: Month(year: 2026, month: 10))) == "From October 2026")
		#expect(CardWords.sankey(.forMonth(month: Month(year: 2026, month: 12))) == "For December 2026")
		#expect(CardWords.sankey(.fromCategory(category: "Groceries")) == "From Groceries")
		#expect(CardWords.sankey(.noPayee) == "(No payee)", "PAR-3: money in with no payee")
		let words = [SankeyLabel.budgeted, .availableFunds, .toBudget, .overbudgeted, .allAccounts, .overspent, .other].compactMap(CardWords.sankey)
		#expect(words == ["Budgeted", "Available funds", "To Budget", "Overbudgeted", "All accounts", "Overspent", "Other"])
		#expect(!words.contains { ["Income", "Expenses", "Spending", "Savings", "Debt paydown"].contains($0) })
	}

	@Test func crossoverNamesItsProjectionWithoutReservedWords() {
		// ST-10.10: Income and Expenses are reserved for the classification's numbers.
		#expect(CardWords.projectedReturn == "Projected investment return")
		#expect(CardWords.crossoverCategories(filtered: false) == "All non-income envelopes")
		#expect(CardWords.crossoverCategories(filtered: true) == "Selected envelopes")
		#expect(CardWords.crossoverProjectedCategories(filtered: false) == "All non-income envelopes, projected")
		#expect(CardWords.crossoverProjectedCategories(filtered: true) == "Selected envelopes, projected")
		let month = Month(year: 2041, month: 3)
		#expect(CardWords.crossoverChart(crossover: month, filtered: false) == "Projected investment return passes all non-income envelopes in March 2041")
		#expect(CardWords.crossoverChart(crossover: nil, filtered: true) == "Projected investment return against selected envelopes")
		let words = [
			CardWords.projectedReturn, CardWords.crossoverProjectedCategories(filtered: false),
			CardWords.crossoverChart(crossover: month, filtered: false), CardWords.crossoverChart(crossover: nil, filtered: false)
		]
		for word in ["income", "expense", "spending", "net profit"] {
			#expect(!words.contains { $0.lowercased().replacing("non-income", with: "").contains(word) }, "\(word)")
		}
	}

	@Test func monteCarloShowsTheCoresSuccessRateWithoutRoundingAgain() {
		#expect(CardWords.successRate(85) == "85%")
		#expect(CardWords.successRate(85.3) == "85.3%")
		#expect(CardWords.successRate(99.9) == "99.9%", "not rounded up to 100")
		#expect(CardWords.successRate(.nan) == "")
		#expect(CardWords.successRateLabel(endAge: 90) == "Success rate to age 90")
		#expect(CardWords.successRateLabel(endAge: 90.5) == "Success rate to age 90.5")
	}

	@Test func theMonteCarloCaptionCountsTheLifetimesActuallyRun() {
		let card = DashboardCard(
			id: "m", kind: .monteCarlo, rawKind: "monte-carlo-card", x: 0, y: 0, width: 4, height: 2, config: .empty,
			content: .monteCarlo(successPercent: 85, startAge: 45, endAge: 90, simulations: 5_000, chart: [])
		)
		let caption = CardWords.caption(card) ?? ""
		#expect(caption.hasPrefix("The success rate is the share of 5,000 simulated runs"))
		#expect(caption.hasSuffix("the money lasts to age 90. It simulates the plan you set rather than your recorded transactions, so it isn't a promise."))
		#expect(card.title == "Monte Carlo analysis")
	}

	@Test func aMonteCarloCardWithOneOffWithdrawalsSaysHowTheyAreTaken() {
		let plan = MonteCarloSettings(
			lumpSums: [MonteCarloLumpSum(id: "a", name: "", age: 62, amount: 1_000_000, adjustsWithInflation: true, sourcePotId: nil, taxRate: 0, taxableFraction: 0)],
			pots: [], usesTaxBands: false, currentAge: 60, targetAge: 90, lastAge: 89,
			newLumpSum: MonteCarloLumpSum(id: "", name: "", age: 65, amount: 1_000_000, adjustsWithInflation: true, sourcePotId: nil, taxRate: 0, taxableFraction: 0)
		)
		var config = WidgetConfig.empty
		config.monteCarlo = plan
		let card = DashboardCard(
			id: "m", kind: .monteCarlo, rawKind: "monte-carlo-card", x: 0, y: 0, width: 4, height: 2, config: config,
			content: .monteCarlo(successPercent: 85, startAge: 60, endAge: 90, simulations: 5_000, chart: [])
		)
		#expect(CardWords.caption(card)?.hasSuffix("lasts to age 90. It simulates the plan you set rather than your recorded transactions, so it isn't a promise.") == true)
		config.monteCarlo?.lumpSums = []
		let none = DashboardCard(id: "m", kind: .monteCarlo, rawKind: "monte-carlo-card", x: 0, y: 0, width: 4, height: 2, config: config, content: card.content)
		#expect(CardWords.caption(none)?.hasSuffix("lasts to age 90. It simulates the plan you set rather than your recorded transactions, so it isn't a promise.") == true)
	}

	@Test func oneOffWithdrawalsAreNamedAndWarnedAboutAsActualsEditorDoes() {
		let pots = [
			MonteCarloPotChoice(id: "spare", name: "", isSurplus: true, accessAge: nil),
			MonteCarloPotChoice(id: "isa", name: "ISA", isSurplus: false, accessAge: nil),
			MonteCarloPotChoice(id: "pension", name: "", isSurplus: false, accessAge: 67)
		]
		let lumpSum = MonteCarloLumpSum(id: "a", name: "", age: 62, amount: 1_000_000, adjustsWithInflation: true, sourcePotId: "pension", taxRate: 0.2, taxableFraction: 0.5)
		let plan = MonteCarloSettings(lumpSums: [lumpSum], pots: pots, usesTaxBands: false, currentAge: 60, targetAge: 90, lastAge: 89, newLumpSum: MonteCarloLumpSum(id: "", name: "", age: 65, amount: 1_000_000, adjustsWithInflation: true, sourcePotId: nil, taxRate: 0, taxableFraction: 0))
		#expect(CardWords.lumpSumName(lumpSum, index: 1) == "One-off 2")
		#expect(plan.sourceChoices.map(\.label) == ["ISA", "Pot 2"], "the surplus pot isn't offered, and isn't counted")
		#expect(CardWords.potLabel(pots, index: 0) == "Surplus cash")
		#expect(plan.warning(for: lumpSum) == "That pot can't be accessed until age 67, so at age 62 this comes from the withdrawal order instead.")
		var late = lumpSum
		late.age = 90
		#expect(plan.warning(for: late) == "Age 90 is outside the plan (ages 60 to 89), so this is never taken.")
		var fromSurplus = lumpSum
		fromSurplus.sourcePotId = "spare"
		#expect(plan.source(of: fromSurplus) == nil && plan.warning(for: fromSurplus) == nil)
		#expect(CardWords.lumpSumTax(lumpSum, usesTaxBands: false) == "20% tax")
		#expect(CardWords.lumpSumTax(lumpSum, usesTaxBands: true) == "50% taxable")
		var untaxed = lumpSum
		untaxed.taxRate = 0
		#expect(CardWords.lumpSumTax(untaxed, usesTaxBands: false) == "Untaxed")
		#expect(plan.newLumpSum.id.isEmpty, "the core gives a new lump sum its id when it's saved")
		#expect(plan.maxTaxRate == 0.75)
	}

	@Test func balanceForecastFootersFollowActualsWordsAndST1010() {
		#expect(CardWords.forecastFooter(source: .schedules, scheduled: 3, filtered: false) == "3 scheduled dates included")
		#expect(CardWords.forecastFooter(source: .schedules, scheduled: 1, filtered: false) == "1 scheduled date included")
		#expect(CardWords.forecastFooter(source: .schedules, scheduled: 2, filtered: true) == "2 scheduled dates included (filtered running total)")
		#expect(CardWords.forecastFooter(source: .schedules, scheduled: 0, filtered: false) == "Nothing scheduled in this range")
		#expect(CardWords.forecastFooter(source: .schedules, scheduled: 0, filtered: true) == "Filtered running total only, with nothing scheduled in this range")
		#expect(CardWords.forecastFooter(source: .trackingBudget, scheduled: 4, filtered: false) == "Budgeted income and expenses included")
		#expect(CardWords.endingBalance == "Ending balance" && CardWords.lowestBalance == "Lowest balance")
	}

	@Test func theForecastCaptionNamesTheRangesEnd() {
		let view = WidgetView.balanceForecast(
			range: WidgetRange(start: "2026-11-01", end: "2026-11-15", mode: "static"), source: .schedules, granularity: .daily,
			zeroBased: false, hasForecast: true, points: [], low: nil, scheduled: 0, filtered: false, today: nil,
			fromToday: false, lines: [], contributors: nil
		)
		let card = DashboardCard(id: "b", kind: .balanceForecast, rawKind: "balance-forecast-card", x: 0, y: 0, width: 4, height: 2, config: .empty, content: view)
		#expect(card.title == "Balance with bills")
		#expect(CardWords.caption(card)?.contains("through November 15, 2026,") == true)
	}

	@Test func aForecastFromTheTrackingBudgetSaysTheRealBalanceWillDiffer() {
		let view = WidgetView.balanceForecast(
			range: WidgetRange(start: "2026-11-01", end: "2026-11-15", mode: "static"), source: .trackingBudget, granularity: .daily,
			zeroBased: false, hasForecast: true, points: [], low: nil, scheduled: 0, filtered: false, today: nil,
			fromToday: false, lines: [], contributors: nil
		)
		let card = DashboardCard(id: "b", kind: .balanceForecast, rawKind: "balance-forecast-card", x: 0, y: 0, width: 4, height: 2, config: .empty, content: view)
		#expect(CardWords.caption(card) == "Your balance plus budgeted income and expenses, leaving out anything that isn't budgeted, so the real balance will differ.")
	}

	@Test func openedMonthlySpendingSaysHowFarTheComparisonCounts() {
		#expect(CardWords.spendingComparisonNote == "When the card shows this month and it's before the 28th, the comparison counts only through the same day of the month, with a budget spread evenly over its days. Otherwise it counts in full.")
		#expect(CardWords.caption(.spending)?.contains("28th") == false, "the dashboard card stays as it was")
	}

	@Test func crossoverSaysWhichReturnItUsesInTwoSentences() {
		let projection = "A projection from your past balances and monthly costs, so real results will differ."
		#expect(CardWords.crossoverCaption(withdrawal: "4%", ownReturn: "5%", pastGrowth: "3%") == "\(projection) It uses a 4% yearly withdrawal rate and the 5% yearly return you set, plus any monthly contribution on this card.", "a return the person set wins over the past")
		#expect(CardWords.crossoverCaption(withdrawal: "4%", ownReturn: "0%", pastGrowth: nil).contains("the 0% yearly return you set"))
		#expect(CardWords.crossoverCaption(withdrawal: "4%", ownReturn: nil, pastGrowth: "3%") == "\(projection) It uses a 4% yearly withdrawal rate, and your balances keep changing at their past 3% a year, deposits and withdrawals included, plus any monthly contribution on this card.")
		#expect(CardWords.crossoverCaption(withdrawal: "4%", ownReturn: nil, pastGrowth: "-2%").contains("keep changing at their past -2% a year"))
		#expect(CardWords.crossoverCaption(withdrawal: "4%", ownReturn: nil, pastGrowth: nil) == "\(projection) It uses a 4% yearly withdrawal rate, and your balances grow only by any monthly contribution on this card.")
		for caption in [CardWords.crossoverCaption(withdrawal: "4%", ownReturn: "5%", pastGrowth: nil), CardWords.crossoverCaption(withdrawal: "4%", ownReturn: nil, pastGrowth: "3%"), CardWords.crossoverCaption(withdrawal: "4%", ownReturn: nil, pastGrowth: nil)] {
			#expect(caption.components(separatedBy: ". ").count == 2, "two sentences: \(caption)")
			#expect(!caption.contains("investment return"))
		}
	}

	@Test func aForecastFromTodayIsHeadedWithItsDaysAndLinesTakeActualsNote() {
		let line = ForecastCardLine(id: "a", name: "Checking", points: [], lowest: nil)
		let view = WidgetView.balanceForecast(
			range: WidgetRange(start: "2026-11-09", end: "2027-02-08", mode: "static"), source: .schedules, granularity: .daily,
			zeroBased: false, hasForecast: true, points: [], low: nil, scheduled: 0, filtered: false, today: 0,
			fromToday: true, lines: [line], contributors: nil
		)
		let card = DashboardCard(id: "b", kind: .balanceForecast, rawKind: "balance-forecast-card", x: 0, y: 0, width: 4, height: 2, config: .empty, content: view)
		#expect(card.subtitle == "From today: November 9, 2026 – February 8, 2027")
		#expect(CardWords.caption(card) == CardWords.forecastLinesNote)
	}

	@Test func contributorWordsFollowActuals() {
		#expect(CardWords.scheduleName("") == "Unnamed")
		#expect(CardWords.scheduleName("Rent") == "Rent")
		#expect(CardWords.otherSchedules(1) == "1 other")
		#expect(CardWords.otherSchedules(3) == "3 others")
		#expect(CardWords.internalTransfers(1) == "1 transfer date between the included accounts cancels out.")
		#expect(CardWords.internalTransfers(2) == "2 transfer dates between the included accounts cancel out.")
		#expect(CardWords.contributorsHeading == "What makes up this balance?")
		#expect(CardWords.contributorsNote == "Bills, paychecks and scheduled transactions follow this report's range and filters, and clicking one opens it. A date that's already been entered counts once, under entered transactions, and transfers between the included accounts cancel out.")
	}

	@Test func theLineEditorWordsAreActuals() {
		#expect(CardWords.savedAccounts(["Checking", "Savings"]) == "Saved account selection: Checking, Savings")
		#expect(CardWords.savedAccounts([]) == "Saved account selection: No accounts")
		#expect(CardWords.line(2) == "Line 2")
		#expect(CardWords.lineEndingHeading == "Ending balance")
		let format = MoneyFormat(currencySymbol: "")
		#expect(CardWords.withSign(120_000, format: format) == "+1,200.00")
		#expect(CardWords.withSign(0, format: format) == "0.00")
		#expect(!CardWords.withSign(-5_000, format: format).hasPrefix("+"))
		#expect(CardWords.linesHint == "A card can compare up to four lines, and one line can combine several accounts when you select them all in its filters.")
	}

	@Test func theFormulaCardShowsWhatTheFormulaReturns() {
		let format = MoneyFormat(currencySymbol: "")
		#expect(CardWords.formula(.number(value: 1500.5), format: format) == ("1,500.50", false))
		#expect(CardWords.formula(.number(value: -0.004), format: format) == ("0.00", false), "half up, as Actual's amountToInteger rounds")
		#expect(CardWords.formula(.number(value: .infinity), format: format) == ("", false), "never NaN, infinity or 0")
		#expect(CardWords.formula(.text(text: "Hello"), format: format) == ("Hello", false))
		#expect(CardWords.formula(.boolean(value: true), format: format) == ("true", false))
		#expect(CardWords.formula(.empty, format: format) == ("", false))
		let error = FormulaError(kind: .divByZero, message: "Formula error: DIV_BY_ZERO")
		#expect(CardWords.formula(.error(error: error), format: format) == ("Formula error: DIV_BY_ZERO", true))
		let yen = MoneyFormat(currencySymbol: "", decimalPlaces: 0)
		#expect(CardWords.formula(.number(value: 33333), format: yen) == ("33,333", false), "a yen result shows at the currency's places")
	}

	@Test func netWorthAndSpendingLabelsChangeWithFilters() {
		#expect(CardWords.netWorth(filtered: false) == "Net worth")
		#expect(CardWords.netWorth(filtered: true) == "Balance of matching rows")
		#expect((CardWords.assets(filtered: false), CardWords.liabilities(filtered: false)) == ("Assets", "Liabilities"))
		#expect((CardWords.assets(filtered: true), CardWords.liabilities(filtered: true)) == ("Positive balances", "Negative balances"))
		#expect(CardWords.spending(filtered: false) == "Everything except income envelopes")
		#expect(CardWords.spending(filtered: true) == "Selected rows")
	}

	@Test func twoMonthsInDifferentYearsBothSayTheirYear() {
		let format = MoneyFormat(currencySymbol: "")
		let january = Month(year: 2027, month: 1), december = Month(year: 2026, month: 12), lastDecember = Month(year: 2025, month: 12)
		for (compare, compareTo) in [(january, december), (december, lastDecember)] {
			let lines = CardWords.spendingLines(mode: .singleMonth, compare: compare, compareTo: compareTo, today: "2027-01-10")
			#expect(lines.month == ReportPeriod.monthYear(compare) && lines.comparison == ReportPeriod.monthYear(compareTo))
			let words = CardWords.comparison(-8_400, mode: .singleMonth, compare: compare, compareTo: compareTo, averageFirst: nil, averageLast: nil, format: format, today: "2027-01-10")
			#expect(words == "84.00 less than \(ReportPeriod.monthYear(compareTo))")
		}
		let november = Month(year: 2026, month: 11)
		#expect(CardWords.spendingLines(mode: .singleMonth, compare: december, compareTo: november, today: "2026-12-26") == ("December", "November"))
		#expect(CardWords.spendingLines(mode: .singleMonth, compare: december, compareTo: november, today: "2027-01-10") == ("December 2026", "November 2026"), "both in a year that's over")
		#expect(CardWords.spendingLines(mode: .budget, compare: december, compareTo: november, today: "2027-01-10").month == "December 2026")
	}

	@Test func anAverageLineSaysHowManyMonthsItAverages() {
		let december = Month(year: 2026, month: 12)
		func line(from first: Month?, to last: Month?) -> String {
			CardWords.spendingLines(mode: .average, compare: december, compareTo: december, averageFirst: first, averageLast: last, today: "2026-12-26").comparison
		}
		#expect(line(from: Month(year: 2026, month: 9), to: Month(year: 2026, month: 11)) == "3-month average")
		#expect(line(from: Month(year: 2025, month: 11), to: Month(year: 2026, month: 1)) == "3-month average")
		#expect(line(from: Month(year: 2026, month: 11), to: Month(year: 2026, month: 11)) == "1-month average")
		#expect(line(from: nil, to: nil) == "Average")
	}

	@Test func whatLoansOweIsComparedWithTheDayBeforeTheCardStarts() {
		let format = MoneyFormat(currencySymbol: "")
		func words(_ change: Int64, _ first: String) -> String { ReportCardWords.owedChange(change, before: first, format: format, today: "2026-12-26") }
		#expect(words(0, "2026-11-01") == "No change since \(ReportCardWords.dates("2026-10-31", "2026-10-31", today: "2026-12-26"))")
		#expect(words(12_300, "2026-11-01").hasPrefix("+123.00 since "))
		#expect(words(12_300, "2026-01-01").contains("2025"), "the day before is last year's")
		#expect(!words(12_300, "2026-11-01").contains("2026"))
	}

	@Test func aNetWorthCardSaysTodayOnlyWhenItReachesToday() {
		func caption(_ interval: NetWorthCardInterval, through end: String) -> String? {
			CardWords.caption(DashboardCard(
				id: "w", kind: .netWorth, rawKind: "net-worth-card", x: 0, y: 0, width: 4, height: 2, config: .empty,
				content: .netWorth(range: WidgetRange(start: "2025-01", end: end, mode: "static"), interval: interval, points: [], netWorth: 0, change: 0, lowest: nil, highest: nil, hasNegative: false, accounts: [], series: [])
			))
		}
		for interval in [NetWorthCardInterval.daily, .weekly] {
			#expect(caption(interval, through: "2025-06")?.hasSuffix("as of the end of June 2025.") == true)
			#expect(caption(interval, through: "2099-01")?.hasSuffix("as of today.") == true)
		}
		#expect(caption(.monthly, through: "2025-06")?.hasSuffix("as of the end of June 2025.") == true)
	}

	@Test func datesInAnotherYearSayTheYear() {
		let january = "2027-01-10"
		#expect(ReportCardWords.dates("2026-12-01", "2026-12-10", today: january).contains("2026"))
		#expect(ReportCardWords.dates("2026-12-10", "2026-12-10", today: january).contains("2026"))
		#expect(!ReportCardWords.dates("2027-01-01", "2027-01-10", today: january).contains("2027"))
	}

	@Test func theSpendingComparisonSaysMoreLessOrSame() {
		// Fred on M8 (ST-10.10): a size, more or less, and what it is compared with.
		let format = MoneyFormat(currencySymbol: "")
		let october = Month(year: 2026, month: 10)
		func line(_ difference: Int64, _ mode: SpendingCardMode) -> String {
			CardWords.comparison(difference, mode: mode, compare: Month(year: 2026, month: 11), compareTo: october, averageFirst: Month(year: 2026, month: 8), averageLast: october, format: format, today: "2026-11-18")
		}
		#expect(line(150_000 - 438_784, .singleMonth) == "2,887.84 less than October")
		#expect(line(12_500, .singleMonth) == "125.00 more than October")
		#expect(line(0, .singleMonth) == "Same as October")
		#expect(line(-2_500, .budget) == "25.00 less than budgeted so far")
		#expect(line(0, .budget) == "Same as budgeted so far")
		#expect(line(4_000, .average) == "40.00 more than the 3-month average")
		#expect(line(0, .average) == "Same as the 3-month average")
		for mode in [SpendingCardMode.singleMonth, .budget, .average] {
			for difference: Int64 in [-1, 0, 1] {
				let words = line(difference, mode).lowercased()
				for reserved in ["spent", "spending", "income", "expenses", "over budget", "under budget"] {
					#expect(!words.contains(reserved), "\(words)")
				}
			}
		}
	}
}

struct FilterChoicesTests {
	@Test func theEditorOffersActualsFilterFieldsWithoutIsBetween() {
		let fields = FilterChoices.all.map(\.field)
		#expect(fields == [.date, .account, .payee, .notes, .category, .categoryGroup, .amount, .amountInflow, .amountOutflow, .cleared, .reconciled, .transfer])
		#expect(!FilterChoices.all.flatMap(\.ops).contains { $0.op == .isBetween })
		#expect(FilterChoices.choice(for: .reconciled)?.ops.map(\.op) == [.is])
		#expect(FilterChoices.choice(for: .date)?.valueKind(for: .is) == .dateMonthOrYear)
		#expect(FilterChoices.choice(for: .payee)?.valueKind(for: .oneOf) == .ids)
	}

	@Test func changingTheOpKeepsAValueOfTheSameKind() {
		let notes = RuleCondition(field: .notes, op: .contains, value: .text(text: "rent"))
		#expect(FilterChoices.setting(.doesNotContain, of: notes, today: "2026-11-18").value == .text(text: "rent"))
		let payee = RuleCondition(field: .payee, op: .is, value: .id(id: "p1"))
		#expect(FilterChoices.setting(.oneOf, of: payee, today: "2026-11-18").value == .ids(ids: []))
		let month = RuleCondition(field: .date, op: .is, value: .month(month: "2026-10"))
		#expect(FilterChoices.setting(.gt, of: month, today: "2026-11-18").value == .date(date: "2026-11-18"), "only is takes a month")
		let moved = FilterChoices.setting(.amount, of: notes, today: "2026-11-18")
		#expect(moved.field == .amount && moved.value == .amount(amount: 0))
	}

	@Test func aSavedFilterOrARawValueStaysAsStored() {
		#expect(!FilterChoices.isEditable(RuleCondition(field: .saved, op: .is, value: .id(id: "f1"))))
		#expect(!FilterChoices.isEditable(RuleCondition(field: .date, op: .is, value: .raw(json: "{}"))))
		#expect(FilterChoices.isEditable(FilterChoices.starter))
		#expect(FilterWords.stored(RuleCondition(field: .saved, op: .is, value: .id(id: "f1"))) == "Saved filter")
	}
}

struct SankeyCardLayoutTests {
	static func node(_ key: String, _ label: SankeyLabel = .other) -> SankeyCardNode {
		SankeyCardNode(key: key, label: label, percentage: "", color: .gray)
	}

	@Test func sourcesStartLeftSinksEndRightAndSpacersAreNeverDrawn() {
		let nodes = [Self.node("payee"), Self.node("account", .allAccounts), Self.node("food"), Self.node("rent"), Self.node("spacer", .hidden)]
		let links = [
			SankeyCardLink(source: 0, target: 1, value: 300, folded: [], color: nil),
			SankeyCardLink(source: 1, target: 2, value: 100, folded: [], color: nil),
			SankeyCardLink(source: 1, target: 3, value: 200, folded: [], color: nil),
			SankeyCardLink(source: 1, target: 4, value: -1, folded: [], color: nil),
			SankeyCardLink(source: 2, target: nil, value: 50, folded: [], color: nil)
		]
		let layout = SankeyCardLayout(nodes: nodes, links: links, size: CGSize(width: 300, height: 200))
		#expect(layout.nodes.map(\.index) == [0, 1, 2, 3])
		#expect(layout.columns == 3)
		func rect(_ index: Int) -> CGRect { layout.nodes.first { $0.index == index }!.rect }
		#expect(rect(0).minX == 0 && rect(2).maxX == 300 && rect(3).maxX == 300)
		#expect(abs(rect(1).height - (rect(2).height + rect(3).height)) < 0.5, "a node is as tall as what flows through it")
		#expect(layout.ribbons.map(\.link) == [0, 1, 2], "no ribbon into a spacer or past the layer range")
		#expect(layout.nodes.allSatisfy { $0.rect.maxY <= 200 })
	}
}
