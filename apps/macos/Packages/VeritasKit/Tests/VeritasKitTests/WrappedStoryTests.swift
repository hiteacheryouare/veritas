import Foundation
import RegexBuilder
import Testing
import VeritasCore
@testable import VeritasKit

/// Wrapped's story from a core report (R-WRAP-1, design/wrapped-story.md):
/// the moments and their order, every moment's words, FC-8's copy rule
/// (every figure is a report field), and R-WRAP-2's redaction (with amounts
/// hidden no moment carries a money amount).
struct WrappedStoryTests {
	static let format = MoneyFormat()
	static let none = ReportLabels(hidden: false, archived: false, deleted: false, closedGoal: false, needsReview: false)

	/// FC-8's W-14 categories, W-8 and W-24's net worth, W-16's refunds-beat-spending out,
	/// W-28's typical month, W-33's no-spend dates and W-35's goals.
	static func report(last: String = "2027-12-31", prior: WrappedPriorYear? = nil) -> WrappedReport {
		let ends: [(UInt32, Int64, Int64)] = [(1, 735_000, 21), (2, 702_000, -25), (3, 760_000, 56), (4, 1_118_300, 553)]
		let monthEnds = ends.map { month, value, share in
			WrappedMonthEnd(month: Month(year: 2027, month: month), date: month == 4 ? last : "2027-0\(month)-28", netWorth: value, share: share)
		}
		return WrappedReport(
			year: 2027, first: "2027-01-01", last: last, hasData: true,
			totalIn: 100_000, totalOut: 115_000, net: -15_000, debtPaydown: 12_000, savings: 0,
			topCategories: [
				WrappedCategory(categoryId: "groceries", name: "Groceries", total: 43_000, labels: none, share: 374),
				WrappedCategory(categoryId: "dining", name: "Dining", total: 30_000, labels: none, share: 261),
				WrappedCategory(categoryId: "fuel", name: "Fuel", total: 17_000, labels: none, share: 148),
				WrappedCategory(categoryId: "fun", name: "Fun", total: 10_000, labels: none, share: 87),
				WrappedCategory(categoryId: "books", name: "Old Books", total: 6_000, labels: ReportLabels(hidden: true, archived: false, deleted: false, closedGoal: false, needsReview: false), share: 52)
			],
			otherCategories: 9_000,
			topGroups: [WrappedGroup(groupId: "food", name: "Food", total: 73_000, share: 635), WrappedGroup(groupId: "life", name: "Life", total: 42_000, share: 365)],
			otherGroups: 0,
			topPayees: [WrappedPayee(payeeId: "market", name: "Market", total: 40_000, count: 12, share: 800), WrappedPayee(payeeId: "cafe", name: "Cafe", total: 10_000, count: 1, share: 200)],
			otherPayees: 0,
			biggestMonth: WrappedMonth(month: Month(year: 2027, month: 3), total: 30_000),
			biggestVsTypical: 5_600,
			noSpend: WrappedNoSpend(first: "2027-01-05", last: "2027-12-31", days: 5, evaluatedDays: 16, longest: WrappedStreak(start: "2027-01-07", days: 2), current: nil,
				dates: ["2027-01-05", "2027-01-07", "2027-01-08", "2027-01-11", "2027-01-14"]),
			completedGoalIds: ["laptop", "trip"],
			netWorthStart: 720_000, netWorthEnd: 1_118_300, netWorthChange: 398_300,
			priorYear: prior ?? WrappedPriorYear(totalIn: .basisPoints(value: 750), totalOut: .newThisYear, net: .basisPoints(value: 15_000), priorNet: 20_000, from: nil),
			shares: WrappedShares(outVsIn: 1_150, net: -150, debtPaydown: 120, savings: 0, biggestMonth: 261, netWorthChange: 553, otherCategories: 78, otherGroups: nil, otherPayees: nil, typicalMonth: 247),
			funFacts: [
				.priorYear(measure: .totalIn, basisPoints: 750),
				.biggestMonthVsTypical(month: Month(year: 2027, month: 3), basisPoints: 5_600),
				.topCategoryShare(categoryId: "groceries", tenths: 374),
				.noSpendShare(days: 5, evaluatedDays: 16, tenths: 313)
			],
			months: [
				WrappedSpendingMonth(month: Month(year: 2027, month: 1), total: 20_000, share: 174),
				WrappedSpendingMonth(month: Month(year: 2027, month: 2), total: -5_000, share: -43),
				WrappedSpendingMonth(month: Month(year: 2027, month: 3), total: 30_000, share: 261),
				WrappedSpendingMonth(month: Month(year: 2027, month: 4), total: 0, share: 0)
			],
			budgetName: "Household",
			monthEnds: monthEnds,
			lowestMonthEnd: monthEnds[1],
			highestMonthEnd: monthEnds[3],
			typicalMonth: 28_400,
			reachedGoals: [
				WrappedReachedGoal(goalId: "laptop", name: "New laptop", deleted: false, month: Month(year: 2027, month: 2)),
				WrappedReachedGoal(goalId: "trip", name: "Trip", deleted: true, month: Month(year: 2027, month: 7))
			]
		)
	}

	static func story(_ report: WrappedReport = report(), redacted: Bool = false, hidesNames: Bool = false) -> WrappedStory {
		WrappedStory(report: report, format: format, redacted: redacted, hidesNames: hidesNames)
	}

	static func moment(_ kind: WrappedMoment.Kind, _ report: WrappedReport = report(), redacted: Bool = false, hidesNames: Bool = false) -> WrappedMoment? {
		story(report, redacted: redacted, hidesNames: hidesNames).moment(kind)
	}

	/// A moment's lines as a reader meets them: the figure with the words that follow it.
	static func lines(_ moment: WrappedMoment) -> [String] {
		var text = moment.text
		let figure = text.removeFirst()
		return moment.line == nil ? [figure] + text : [figure + " " + text.removeFirst()] + text
	}

	/// A money amount as any format writes one: the currency symbol, or digits
	/// with two decimal places that aren't a percentage.
	static func moneyFigures(in text: String, format: MoneyFormat = format) -> [String] {
		var found: [String] = []
		if text.contains(format.currencySymbol) { found.append(text) }
		let separator = Regex<Substring>(verbatim: format.decimalSeparator)
		let amount = Regex { One(.digit); separator; One(.digit); One(.digit); NegativeLookahead { CharacterClass(.digit, .anyOf("%")) } }
		if text.firstMatch(of: amount) != nil { found.append(text) }
		return found
	}


	// MARK: The story

	@Test func theMomentsRunInOrder() {
		#expect(Self.story().moments.map(\.kind) == [.opening, .ledger, .category, .payee, .paidDown, .shape, .quietDays, .goals, .netWorth])
	}

	@Test func aMomentWithNoDataIsLeftOut() {
		var report = Self.report()
		report.debtPaydown = 0
		report.reachedGoals = []
		report.topPayees = []
		let kinds = Self.story(report).moments.map(\.kind)
		#expect(!kinds.contains(.paidDown))
		#expect(!kinds.contains(.goals))
		#expect(!kinds.contains(.payee))
		#expect(kinds.contains(.category))
	}

	@Test func aBiggestMonthThatIsTheTypicalMonthHasNoMoment() {
		// Fred: with one month of spending, or all alike, "biggest" says nothing. Decided from the report, so both modes agree.
		for comparison in [nil, 0 as Int64] {
			var report = Self.report()
			report.biggestVsTypical = comparison
			for redacted in [false, true] {
				#expect(Self.moment(.shape, report, redacted: redacted) == nil)
			}
		}
	}

	@Test func anEmptyYearIsTheOpeningAlone() {
		var report = Self.report()
		report.hasData = false
		let story = Self.story(report)
		#expect(story.moments.map(\.kind) == [.opening])
		#expect(story.moments.first?.detail == "Nothing was recorded in 2027.")
	}

	@Test func noMomentExplainsHowItsFiguresAreCounted() {
		for redacted in [false, true] {
			let text = Self.story(redacted: redacted).text.joined(separator: " ")
			for phrase in ["counted", "See page", "after refunds", "aren't in", "rank by", "Your year", "journey", "insights"] {
				#expect(!text.contains(phrase), "\(phrase): \(text)")
			}
		}
	}

	/// FC-8: bills and loan lines don't break a no-spend day, so no moment says nothing was spent.
	@Test func noMomentSaysNothingWasSpent() {
		for redacted in [false, true] {
			for line in Self.story(redacted: redacted).text {
				#expect(!line.localizedCaseInsensitiveContains("spent nothing"), "\(line)")
				#expect(!line.localizedCaseInsensitiveContains("nothing spent"), "\(line)")
				#expect(!line.localizedCaseInsensitiveContains("went out"), "\(line)")
			}
		}
	}

	// MARK: Words

	@Test func amountsShowTheCoresFigures() {
		let opening = Self.moment(.opening)
		#expect(opening?.figure == "2027")
		#expect(opening?.line == "Household")
		#expect(opening?.detail == "January 1 to December 31.")
		let ledger = Self.moment(.ledger)
		#expect(ledger?.figure == "$1,000.00")
		#expect(ledger?.line == "came in.")
		#expect(ledger?.detail == "You spent $1,150.00. That's $150.00 more than came in.")
		#expect(ledger?.chart == nil, "out is more than in, so there is no bar to split")
		#expect(Self.moment(.category)?.figure == "Groceries")
		#expect(Self.moment(.category)?.line == "took the largest share.")
		#expect(Self.moment(.category)?.detail == "$430.00, or 37.4% of all spending in envelopes.")
		if case .ranking(let rows)? = Self.moment(.category)?.chart {
			#expect(rows.map(\.label) == ["Groceries", "Dining", "Fuel", "Fun", "Old Books (hidden)", "Everything else"])
		} else { Issue.record("a ranking") }
		#expect(Self.moment(.payee)?.figure == "Market")
		#expect(Self.moment(.payee)?.detail == "$400.00 across 12 payments.")
		#expect(Self.moment(.paidDown)?.figure == "$120.00")
		#expect(Self.moment(.paidDown)?.line == "paid toward debt.")
		#expect(Self.moment(.paidDown)?.detail == nil)
		#expect(Self.moment(.shape)?.figure == "March")
		#expect(Self.moment(.shape)?.detail == "$300.00, 56% more than your typical month.")
		#expect(Self.moment(.goals)?.figure == "2")
		#expect(Self.moment(.goals)?.line == "goals reached.")
		#expect(Self.moment(.goals)?.detail == "New laptop in February and (deleted) Trip in July.")
		#expect(Self.moment(.netWorth)?.figure == "+$3,983.00")
		#expect(Self.moment(.netWorth)?.line == "Net worth went up.")
		#expect(Self.moment(.netWorth)?.detail == "From $7,200.00 at the start of 2027 to $11,183.00 on December 31.")
	}

	@Test func aSurplusYearSaysWhatWasLeftAndComparesWithLastYear() {
		var report = Self.report()
		report.net = 30_000
		report.shares.outVsIn = 700
		report.shares.net = 300
		#expect(Self.moment(.ledger, report)?.detail == "You spent $1,150.00. Net profit was $300.00, 150% more than in 2026.")
		if case .proportion(let segments)? = Self.moment(.ledger, report)?.chart {
			#expect(segments.map(\.label) == ["spent 70.0%", "net profit 30.0%"])
		} else { Issue.record("a proportion bar") }
		report.priorYear.net = .basisPoints(value: -320)
		#expect(Self.moment(.ledger, report)?.detail == "You spent $1,150.00. Net profit was $300.00, 3.2% less than in 2026.")
	}

	@Test func w9c_aPriorYearThatCameUpShortIsNotCalledLess() {
		var report = Self.report()
		report.net = 50_000
		report.shares.net = 500
		report.priorYear.net = .basisPoints(value: 2_500)
		report.priorYear.priorNet = 40_000
		#expect(Self.moment(.ledger, report)?.detail?.contains("Net profit was $500.00, 25% more than in 2026.") == true)
		report.net = 10_000
		report.priorYear.net = .basisPoints(value: 15_000)
		report.priorYear.priorNet = -20_000
		let detail = Self.moment(.ledger, report)?.detail ?? ""
		#expect(detail.contains("Net profit was $100.00.") && !detail.contains("more than") && !detail.contains("less than"), "\(detail)")
		report.priorYear.priorNet = 0
		let zero = Self.moment(.ledger, report)?.detail ?? ""
		#expect(!zero.contains("than in 2026"), "\(zero)")
	}

	@Test func paidDownAndSavedKeepTheTwoApart() {
		var report = Self.report()
		report.savings = 48_000
		report.shares.savings = 480
		let shown = Self.moment(.paidDown, report)
		#expect(shown?.figure == "$120.00")
		#expect(shown?.detail == "$480.00 moved to savings.")
		let hidden = Self.moment(.paidDown, report, redacted: true)
		#expect(hidden?.figure == "12.0%")
		#expect(hidden?.line == "of what came in paid toward debt.")
		#expect(hidden?.detail == "48.0% of what came in moved to savings.")
		report.debtPaydown = 0
		#expect(Self.moment(.paidDown, report)?.figure == "$480.00", "a half that is 0 is skipped")
		#expect(Self.moment(.paidDown, report)?.line == "moved to savings.")
	}

	/// W-45: a half below 0 is written with its magnitude and the direction in words.
	@Test func w45_savingsTakenOutReadsMovedOutOfSavings() {
		var report = Self.report()
		report.debtPaydown = 0
		report.savings = -25_000
		report.shares.debtPaydown = nil
		report.shares.savings = -250
		let shown = Self.moment(.paidDown, report)
		#expect(shown?.figure == "$250.00")
		#expect(shown?.line == "moved out of savings.")
		#expect(shown?.detail == nil)
		let hidden = Self.moment(.paidDown, report, redacted: true)
		#expect(hidden?.figure == "25.0%")
		#expect(hidden?.line == "of what came in moved out of savings.")
		report.shares.savings = nil
		let absent = Self.moment(.paidDown, report, redacted: true)
		#expect(absent?.figure == WrappedWords.notApplicable)
		#expect(absent?.line == "Moved out of savings, as a share of what came in.")
	}

	@Test func w45_debtAddedToReadsAddedToDebtAndTheDetailFollows() {
		var report = Self.report()
		report.debtPaydown = -12_000
		report.savings = 25_000
		report.shares.debtPaydown = -120
		report.shares.savings = 250
		let shown = Self.moment(.paidDown, report)
		#expect(shown?.figure == "$120.00")
		#expect(shown?.line == "added to debt.")
		#expect(shown?.detail == "$250.00 moved to savings.")
		#expect(shown?.chart == nil, "a chart needs both halves above 0")
		let hidden = Self.moment(.paidDown, report, redacted: true)
		#expect(hidden?.figure == "12.0%")
		#expect(hidden?.line == "of what came in was added to debt.")
		#expect(hidden?.detail == "25.0% of what came in moved to savings.")
		#expect(hidden?.chart == nil)
		report.savings = -25_000
		report.shares.savings = -250
		#expect(Self.moment(.paidDown, report)?.detail == "$250.00 moved out of savings.")
		#expect(Self.moment(.paidDown, report, redacted: true)?.detail == "25.0% of what came in moved out of savings.")
		report.shares.debtPaydown = nil
		report.shares.savings = nil
		let absent = Self.moment(.paidDown, report, redacted: true)
		#expect(absent?.line == "Added to debt, as a share of what came in.")
		#expect(absent?.detail == "Moved out of savings, as a share of what came in.")
	}

	@Test func w45_noNegativeHalfPrintsASignOrAJudgmentWord() {
		var report = Self.report()
		report.debtPaydown = -12_000
		report.savings = -25_000
		report.shares.debtPaydown = -120
		report.shares.savings = -250
		for redacted in [false, true] {
			let words = Self.lines(Self.moment(.paidDown, report, redacted: redacted)!).joined(separator: " ")
			#expect(!words.contains("-") && !words.contains("\u{2212}"), "\(words)")
			#expect(!words.contains("only") && !words.contains("just") && !words.contains("unfortunately"), "\(words)")
		}
	}

	@Test func theTwoRowChartNeedsBothHalvesAboveZero() {
		var report = Self.report()
		report.savings = 48_000
		report.shares.savings = 480
		for redacted in [false, true] {
			if case .ranking(let rows)? = Self.moment(.paidDown, report, redacted: redacted)?.chart {
				#expect(rows.map(\.id) == ["debt", "savings"])
			} else { Issue.record("two rows") }
		}
	}

	@Test func theShapeOfTheYearDrawsTheCoresMonthsByShare() {
		let shown = Self.moment(.shape)
		guard case .months(let columns, let reference)? = shown?.chart else { Issue.record("a column chart"); return }
		#expect(columns.map(\.share) == [174, -43, 261, 0])
		#expect(columns.map(\.slot) == [0, 1, 2, 3])
		#expect(columns.map(\.isBiggest) == [false, false, true, false])
		#expect(columns.map(\.isRefund) == [false, true, false, false])
		#expect(columns.map(\.spoken) == ["January, $200.00", "February, refund month, \u{2212}$50.00", "March, $300.00", "April, $0.00"])
		#expect(reference?.label == "typical month $284.00")

		let hidden = Self.moment(.shape, redacted: true)
		guard case .months(let hiddenColumns, let hiddenReference)? = hidden?.chart else { Issue.record("a column chart"); return }
		#expect(hiddenColumns.map(\.share) == [174, -43, 261, 0], "the same columns with amounts hidden")
		#expect(hiddenColumns.first?.spoken == "January, 17.4% of total out")
		#expect(hiddenReference?.label == "typical month")
		#expect(hidden?.detail == "26.1% of the year's spending, 56% more than your typical month.")
	}

	@Test func theTypicalMonthLineNeedsAPositiveTypicalMonth() {
		var report = Self.report()
		report.typicalMonth = -5_000
		if case .months(_, let reference)? = Self.moment(.shape, report)?.chart { #expect(reference == nil, "W-32") }
		report.typicalMonth = 28_400
		report.shares.typicalMonth = nil
		if case .months(_, let reference)? = Self.moment(.shape, report)?.chart { #expect(reference == nil) }
	}

	@Test func netWorthDrawsTheMonthEnds() {
		guard case .line(let points, let title)? = Self.moment(.netWorth)?.chart else { Issue.record("a line"); return }
		#expect(points.map(\.value) == [735_000, 702_000, 760_000, 1_118_300])
		#expect(title == "Net worth")
		let hidden = Self.moment(.netWorth, redacted: true)
		guard case .line(let shares, let hiddenTitle)? = hidden?.chart else { Issue.record("a line"); return }
		#expect(shares.map(\.value) == [21, -25, 56, 553], "N1's tenths")
		#expect(hiddenTitle == "Change in net worth since the start of 2027")
		#expect(hidden?.figure == "+55.3%")
	}

	@Test func aRedactedNetWorthWithNoOpeningShareReadsNAAndDrawsNoLine() {
		var report = Self.report()
		report.shares.netWorthChange = nil
		report.monthEnds = report.monthEnds.map { WrappedMonthEnd(month: $0.month, date: $0.date, netWorth: $0.netWorth, share: nil) }
		let hidden = Self.moment(.netWorth, report, redacted: true)
		#expect(hidden?.figure == "n/a")
		#expect(hidden?.detail == "Since the start of 2027.")
		#expect(hidden?.chart == nil)
		if case .line(let points, _)? = Self.moment(.netWorth, report)?.chart { #expect(points.count == 4) } else { Issue.record("shown draws the line") }
	}

	@Test func aOneDayYearNamesItsDayOnce() {
		var report = Self.report()
		report.noSpend = WrappedNoSpend(first: "2027-01-05", last: "2027-01-05", days: 1, evaluatedDays: 1, longest: nil, current: nil, dates: ["2027-01-05"])
		report.funFacts = [.noSpendShare(days: 1, evaluatedDays: 1, tenths: 1_000)]
		#expect(Self.moment(.quietDays, report)?.figure == "1")
		#expect(Self.moment(.quietDays, report)?.detail == "100.0% of the 1 day in your budget, January 5.")
		report.funFacts = []
		#expect(Self.moment(.quietDays, report)?.detail == "That's out of the 1 day in your budget, January 5.")
	}

	@Test func quietDaysUseTheCoresDates() {
		for redacted in [false, true] {
			let moment = Self.moment(.quietDays, redacted: redacted)
			#expect(moment?.figure == "5")
			#expect(moment?.line == "no-spend days.")
			#expect(moment?.detail == "31.3% of the 16 days from January 5 to December 31. The longest run was 2 days, from January 7.")
			if case .calendar(let calendar, _)? = moment?.chart {
				#expect(calendar.dates.count == 5)
				#expect(calendar.months == ["January: no-spend days 5, 7, 8, 11, 14"])
			} else { Issue.record("a calendar") }
		}
	}

	@Test func theYearToDateSaysSoAndComparesWithTheSameDays() {
		let story = Self.story(Self.report(last: "2027-04-10"))
		#expect(story.isYearToDate)
		#expect(story.credit == "2027 Wrapped, through April 10")
		#expect(Self.story().credit == "2027 Wrapped")
		#expect(story.moment(.opening)?.detail == "January 1 to April 10.")
		#expect(story.moment(.netWorth)?.detail == "From $7,200.00 at the start of 2027 to $11,183.00 on April 10.")
		var surplus = Self.report(last: "2027-04-10")
		surplus.net = 30_000
		#expect(Self.moment(.ledger, surplus)?.detail?.contains("150% more than at this point in 2026") == true)
		#expect(Self.moment(.shape, Self.report(last: "2027-04-10"), redacted: true)?.detail == "26.1% of spending so far, 56% more than your typical month.")
	}

	@Test func aPartialPriorYearIsNeverCompared() {
		let prior = WrappedPriorYear(totalIn: .basisPoints(value: 53_073), totalOut: .basisPoints(value: 92_153), net: .newThisYear, from: "2025-11-01")
		for redacted in [false, true] {
			let ledger = Self.moment(.ledger, Self.report(prior: prior), redacted: redacted)
			let words = Self.lines(ledger!).joined(separator: " ")
			#expect(!words.contains(" vs "), "\(words)")
			#expect(!words.contains("New this year"), "\(words)")
			#expect(!words.contains("530") && !words.contains("921"), "\(words)")
			#expect(ledger?.detail?.contains("Your budget starts November 1, 2025, so there's no full year before it to compare with.") == true, "\(ledger?.detail ?? "")")
		}
	}

	// MARK: Hide amounts (R-WRAP-2)

	@Test func redactedMomentsCarryNoMoneyAmount() {
		let report = Self.report()
		let text = Self.story(report, redacted: true).text
		#expect(!text.isEmpty)
		for line in text {
			#expect(Self.moneyFigures(in: line).isEmpty, "\(line)")
		}
		let amounts = [report.totalIn, report.totalOut, report.net, report.debtPaydown, report.netWorthStart, report.netWorthEnd, report.netWorthChange, report.otherCategories, report.typicalMonth ?? 0]
			+ report.topCategories.map(\.total) + report.topPayees.map(\.total) + [report.biggestMonth?.total ?? 0]
			+ report.monthEnds.map(\.netWorth) + report.months.map(\.total)
		for amount in amounts where amount != 0 {
			for line in text {
				#expect(!line.contains(Self.format.amount(amount)), "\(amount) in \(line)")
			}
		}
	}

	@Test func redactedMomentsShowTheCoresShares() {
		let ledger = Self.moment(.ledger, redacted: true)
		#expect(ledger?.figure == "115.0%")
		#expect(ledger?.line == "of what came in was spent.")
		#expect(ledger?.detail == "That's 15.0% more than came in.")
		let category = Self.moment(.category, redacted: true)
		#expect(category?.detail == "37.4% of all spending in envelopes.")
		if case .ranking(let rows)? = category?.chart, case .ranking(let shownRows)? = Self.moment(.category)?.chart {
			#expect(rows.map(\.value) == ["37.4%", "26.1%", "14.8%", "8.7%", "5.2%", "7.8%"])
			#expect(rows.map(\.share) == shownRows.map(\.share), "the bars are the same either way")
		} else { Issue.record("a ranking") }
		#expect(Self.moment(.payee, redacted: true)?.detail == "80.0% of what went to payees, across 12 payments.")
	}

	@Test func aRefundHeavyYearHasNoNegativeSpentSentence() {
		var report = Self.report()
		report.shares.outVsIn = -3
		report.shares.net = 1_003
		let ledger = Self.moment(.ledger, report, redacted: true)
		#expect(ledger?.figure == "\u{2212}0.3%")
		#expect(ledger?.line == "Spent, as a share of what came in.")
		#expect(ledger?.detail == "Net profit was 100.3% of what came in.")
	}

	@Test func aShareTheCoreLeavesOutReadsNAInItsOwnSlot() {
		var report = Self.report()
		report.shares.outVsIn = nil
		report.shares.net = nil
		let ledger = Self.moment(.ledger, report, redacted: true)
		#expect(ledger?.figure == "n/a")
		#expect(ledger?.line == "Spent, as a share of what came in.", "never a sentence that says a figure is n/a")
		#expect(ledger?.detail == "You spent more than came in.")
	}

	@Test func aGoalWhoseCategoryIsGoneSaysSo() {
		var report = Self.report()
		report.reachedGoals = [WrappedReachedGoal(goalId: "lost", name: "", deleted: true, month: Month(year: 2027, month: 5))]
		#expect(Self.moment(.goals, report)?.detail == "(deleted envelope) in May.")
	}

	// MARK: Share cards hide names

	@Test func aCardWithNamesHiddenDropsTheBudgetPayeesAndGoals() {
		let report = Self.report()
		for redacted in [false, true] {
			let story = Self.story(report, redacted: redacted, hidesNames: true)
			let text = story.text.joined(separator: " ")
			for name in ["Household", "Market", "Cafe", "New laptop", "Trip"] {
				#expect(!text.contains(name), "\(name): \(text)")
			}
			#expect(story.moment(.opening)?.line == nil)
			#expect(story.moment(.payee)?.figure == "12")
			#expect(story.moment(.payee)?.line == "payments to the payee you paid the most.")
			#expect(story.moment(.goals)?.detail == "Reached in February and July.")
			#expect(story.moment(.category)?.figure == "Groceries", "category names stay")
		}
	}

	@Test func theSameMomentsAppearWithNamesHidden() {
		for (name, report) in Self.parityReports {
			for redacted in [false, true] {
				#expect(Self.story(report, redacted: redacted).moments.map(\.kind) == Self.story(report, redacted: redacted, hidesNames: true).moments.map(\.kind), "\(name)")
			}
		}
	}

	/// docs/finance/forecasting.md W-37: total in and total out of 500000, net 0.
	static func zeroNet(totalIn: Int64 = 500_000) -> WrappedReport {
		var report = Self.report()
		report.totalIn = totalIn
		report.totalOut = totalIn
		report.net = 0
		report.shares.outVsIn = 1_000
		report.shares.net = 0
		return report
	}

	/// W-23: transfers only, so nothing came in or was spent.
	static var transfersOnly: WrappedReport {
		var report = Self.report()
		report.totalIn = 0
		report.totalOut = 0
		report.net = 0
		report.shares.outVsIn = nil
		report.shares.net = nil
		return report
	}

	static func zeroNet(priorNet: Int64) -> WrappedReport {
		let change: YearChange = priorNet > 0 ? .basisPoints(value: -10_000) : .basisPoints(value: 10_000)
		var report = zeroNet()
		report.priorYear = WrappedPriorYear(totalIn: .newThisYear, totalOut: .newThisYear, net: change, from: nil)
		return report
	}

	@Test func w37_aZeroNetIsCoveredInBothModes() {
		let covered = "What came in covered what was spent."
		for redacted in [false, true] {
			#expect(Self.moment(.ledger, Self.zeroNet(), redacted: redacted)?.detail?.contains(covered) == true, "not \"Net profit was $0.00\" or \"Net profit was 0.0% of what came in.\"")
		}
		var reversed = Self.zeroNet(totalIn: -20_000)
		reversed.shares.outVsIn = nil
		reversed.shares.net = nil
		for redacted in [false, true] {
			#expect(Self.moment(.ledger, reversed, redacted: redacted)?.detail?.contains(covered) == true, "W-37's variant")
		}
	}

	/// W-37: a partial prior year says so once, in the detail.
	@Test func w37_aZeroNetOnAPartialPriorYearSaysSoOnce() {
		let line = "Your budget starts September 1, 2026, so there's no full year before it to compare with."
		var report = Self.zeroNet()
		report.priorYear = WrappedPriorYear(totalIn: .newThisYear, totalOut: .newThisYear, net: .basisPoints(value: -10_000), from: "2026-09-01")
		for redacted in [false, true] {
			let ledger = Self.moment(.ledger, report, redacted: redacted)
			#expect(ledger?.detail?.hasSuffix("What came in covered what was spent. \(line)") == true, "\(ledger?.detail ?? "")")
			#expect(Self.lines(ledger!).filter { $0.contains("no full year before it") }.count == 1)
		}
	}

	@Test func w23_aYearOfTransfersOnlyWritesNoNetSentence() {
		for redacted in [false, true] {
			let ledger = Self.moment(.ledger, Self.transfersOnly, redacted: redacted)
			#expect(ledger != nil)
			#expect(ledger?.detail?.contains("covered") != true && ledger?.detail?.contains("short") != true && ledger?.detail?.contains("left") != true, "FC-8 rule 3: no net sentence in either mode")
		}
	}

	// MARK: Hide amounts never reflows

	/// The cowboy's ten reports (a full year, a year to date, no shares, no
	/// opening net worth, a refund-heavy year, no typical share, an empty
	/// year, one month, no goals, and no prior year), W-37's zero net and
	/// W-23's transfers-only year.
	static var parityReports: [(String, WrappedReport)] {
		var noShares = Self.report()
		noShares.shares = WrappedShares(outVsIn: nil, net: nil, debtPaydown: nil, savings: nil, biggestMonth: nil, netWorthChange: nil, otherCategories: nil, otherGroups: nil, otherPayees: nil, typicalMonth: nil)
		noShares.months = noShares.months.map { WrappedSpendingMonth(month: $0.month, total: $0.total, share: nil) }
		var noOpening = Self.report()
		noOpening.netWorthStart = 0
		noOpening.shares.netWorthChange = nil
		noOpening.monthEnds = noOpening.monthEnds.map { WrappedMonthEnd(month: $0.month, date: $0.date, netWorth: $0.netWorth, share: nil) }
		var refundHeavy = Self.report()
		refundHeavy.totalOut = -250
		refundHeavy.shares.outVsIn = -3
		refundHeavy.shares.net = 1_003
		var noTypical = Self.report()
		noTypical.shares.typicalMonth = nil
		var empty = Self.report()
		empty.hasData = false
		var oneMonth = Self.report(last: "2027-01-31")
		oneMonth.months = [oneMonth.months[0]]
		oneMonth.monthEnds = [WrappedMonthEnd(month: Month(year: 2027, month: 1), date: "2027-01-31", netWorth: 735_000, share: 21)]
		oneMonth.lowestMonthEnd = oneMonth.monthEnds[0]
		oneMonth.highestMonthEnd = oneMonth.monthEnds[0]
		oneMonth.biggestMonth = WrappedMonth(month: Month(year: 2027, month: 1), total: 20_000)
		oneMonth.shares.biggestMonth = 174
		var noGoals = Self.report()
		noGoals.reachedGoals = []
		noGoals.completedGoalIds = []
		var noPrior = Self.report(prior: WrappedPriorYear(totalIn: .newThisYear, totalOut: .newThisYear, net: .newThisYear, from: "2027-01-01"))
		noPrior.funFacts.removeAll { if case .priorYear = $0 { true } else { false } }
		return [("full year", Self.report()), ("year to date", Self.report(last: "2027-04-10")), ("no shares", noShares),
			("no opening net worth", noOpening), ("refund-heavy", refundHeavy), ("no typical share", noTypical),
			("empty year", empty), ("one month", oneMonth), ("no goals", noGoals), ("no prior year", noPrior),
			("zero net", Self.zeroNet()), ("transfers only", Self.transfersOnly)]
	}

	/// A moment's shape: which of its parts exist.
	struct Shape: Equatable {
		let line: Bool
		let detail: Bool
		let chart: String?

		init(_ moment: WrappedMoment) {
			line = moment.line != nil
			detail = moment.detail != nil
			chart = moment.chart.map { chart in
				switch chart {
				case .proportion: "proportion"
				case .ranking(let rows): "ranking \(rows.map(\.id))"
				case .months(let columns, let reference): "months \(columns.map(\.id)) \(reference != nil)"
				case .line(let points, _): "line \(points.count)"
				case .calendar: "calendar"
				case .timeline(let milestones): "timeline \(milestones.map(\.id))"
				}
			}
		}
	}

	@Test func bothModesHaveTheSameShapeOnEveryMoment() {
		// Presence is decided once, from the unredacted report. Two exceptions:
		// W-23's redacted ledger has no sentence left once the spent figure
		// moves into the figure slot, and with no opening net worth (N1) the
		// redacted net worth has no line.
		for (name, report) in Self.parityReports {
			let shown = Self.story(report, redacted: false)
			let hidden = Self.story(report, redacted: true)
			#expect(shown.moments.map(\.kind) == hidden.moments.map(\.kind), "\(name): the same moments")
			for (moment, twin) in zip(shown.moments, hidden.moments) {
				var expected = Shape(moment)
				var actual = Shape(twin)
				if name == "transfers only", moment.kind == .ledger { expected = Shape(twin); actual = expected }
				if name == "no opening net worth", moment.kind == .netWorth { expected = Shape(twin) }
				#expect(expected.line == actual.line && expected.chart == actual.chart, "\(name), \(moment.kind): shown \(expected) hidden \(actual)")
				#expect(expected.detail == actual.detail || (name == "transfers only"), "\(name), \(moment.kind): shown \(expected) hidden \(actual)")
			}
		}
	}

	// MARK: FC-8's copy rule

	/// A figure as Wrapped writes one, read as a whole: a date with its month
	/// name, a count with its unit, or a number with its sign, currency,
	/// grouping, decimals and percent sign. "3 goals" is one token, so an
	/// unrelated 3 elsewhere can't vouch for it.
	static var figure: Regex<Substring> {
		/(?:January|February|March|April|May|June|July|August|September|October|November|December) \d{1,2}(?:, \d{4})?|\d+(?:,\d{3})* (?:no-spend days?|days?|months?|payments?|goals?)\b|[+\-\x{2212}]?[$€£¥]?\d+(?:,\d{3})*(?:\.\d+)?%?/
	}

	static func tokens(in line: String) -> [String] {
		line.matches(of: figure).map { String($0.output) }
	}

	/// Every token the issue may write from the report's fields (copy rule 1),
	/// read from the same formatted strings the pages use. With `redacted`
	/// (R-WRAP-2) no amount is allowed in any form: only shares, basis points,
	/// counts and dates.
	static func allowedTokens(_ report: WrappedReport, redacted: Bool) -> Set<String> {
		let format = Self.format
		var amounts = [report.totalIn, report.totalOut, report.net, report.debtPaydown, report.savings, report.otherCategories, report.otherGroups, report.otherPayees,
			report.netWorthStart, report.netWorthEnd, report.netWorthChange, report.biggestMonth?.total, report.typicalMonth].compactMap(\.self)
		amounts += report.topCategories.map(\.total) + report.topGroups.map(\.total) + report.topPayees.map(\.total)
		amounts += report.months.map(\.total) + report.monthEnds.map(\.netWorth)
		var shares = [report.shares.outVsIn, report.shares.net, report.shares.debtPaydown, report.shares.savings, report.shares.biggestMonth, report.shares.netWorthChange,
			report.shares.otherCategories, report.shares.otherGroups, report.shares.otherPayees, report.shares.typicalMonth].compactMap(\.self)
		shares += report.topCategories.map(\.share) + report.topGroups.map(\.share) + report.topPayees.map(\.share)
		shares += report.months.compactMap(\.share) + report.monthEnds.compactMap(\.share)
		if redacted, report.shares.outVsIn != nil { shares.append(1_000) }
		for fact in report.funFacts {
			switch fact {
			case .topCategoryShare(_, let tenths), .noSpendShare(_, _, let tenths): shares.append(tenths)
			default: break
			}
		}
		var basisPoints = [report.biggestVsTypical].compactMap(\.self)
		for change in [report.priorYear.totalIn, report.priorYear.totalOut, report.priorYear.net] {
			if case .basisPoints(let value) = change { basisPoints.append(value) }
		}
		var dates = [report.first, report.last, report.noSpend.first, report.noSpend.last, report.noSpend.longest?.start, report.priorYear.from].compactMap(\.self)
		dates += report.monthEnds.map(\.date)
		var written = redacted ? [] : amounts.flatMap { [format.currency($0), format.currencyMagnitude($0), format.amount($0), "+" + format.currency($0)] }
		written += shares.flatMap { [WrappedWords.percent($0, format: format), WrappedWords.percent(abs($0), format: format), WrappedWords.signedPercent($0, format: format)] }
		written += basisPoints.flatMap { [WrappedWords.basisPoints($0, format: format), WrappedWords.basisPoints(abs($0), format: format), WrappedWords.signedBasisPoints($0, format: format)] }
		written += dates.flatMap { [WrappedWords.day($0), WrappedWords.day($0, withYear: true)] }
		let noSpend = report.noSpend
		written += [noSpend.days == 1 ? "1 no-spend day" : "\(WrappedWords.count(noSpend.days)) no-spend days", WrappedWords.days(noSpend.evaluatedDays)]
		written += [noSpend.longest?.days].compactMap(\.self).map(WrappedWords.days)
		written += report.topPayees.map { WrappedWords.payments($0.count) }
		written += [report.reachedGoals.count == 1 ? "1 goal" : "\(WrappedWords.count(report.reachedGoals.count)) goals"]
		written += [String(report.year), String(report.year - 1)]
		return Set(written.flatMap(tokens))
	}

	/// The tokens in `moment`'s text that no report field accounts for. Day
	/// numbers are allowed only in the calendar's lines, where they are N3's dates.
	static func strays(on moment: WrappedMoment, allowed: Set<String>) -> [String] {
		var calendarDays = Set<String>()
		if case .calendar(let calendar, _)? = moment.chart { calendarDays = Set(calendar.dates.compactMap { Int($0.suffix(2)) }.map(String.init)) }
		var found: [String] = []
		for line in Self.lines(moment) {
			let extra = line.hasPrefix("January:") || line.contains(": no-spend days") ? calendarDays : []
			found += tokens(in: line).filter { !allowed.contains($0) && !extra.contains($0) }.map { "\($0) in \(line)" }
		}
		return found
	}

	@Test func everyFigureOnEveryMomentIsAReportField() {
		for (_, report) in Self.parityReports {
			for redacted in [false, true] {
				let allowed = Self.allowedTokens(report, redacted: redacted)
				for moment in Self.story(report, redacted: redacted).moments {
					let strays = Self.strays(on: moment, allowed: allowed)
					#expect(strays.isEmpty, "\(moment.kind): \(strays)")
				}
			}
		}
	}

	@Test func anInventedFigureIsCaught() {
		let report = Self.report()
		let allowed = Self.allowedTokens(report, redacted: false)
		let planted = ["Lunch came to $12.34.", "A run of 7 days.", "You reached 3 goals.", "That was 15 days.", "It rose 9.9%.",
			"A total of 164.28.", "Out came 9,876.54.", "Over 37 months.", "\u{20AC}1,000.00 came in."]
		for line in planted {
			var moment = WrappedMoment(kind: .shape, figure: "March")
			moment.detail = line
			#expect(!Self.strays(on: moment, allowed: allowed).isEmpty, "\(line)")
		}
	}

	@Test func aRedactedMomentCanHoldNoAmountInAnyForm() {
		let report = Self.report()
		let allowed = Self.allowedTokens(report, redacted: true)
		for line in ["typical month 284", "typical month $284.00", "came to 1,150", "Today 11,183.00"] {
			var moment = WrappedMoment(kind: .shape, figure: "March")
			moment.detail = line
			#expect(!Self.strays(on: moment, allowed: allowed).isEmpty, "\(line)")
		}
	}

	@Test func aBiggestMonthWithoutAComparisonStatesOnlyItsAmount() {
		var report = Self.report()
		report.biggestVsTypical = 10
		report.funFacts.removeAll { if case .biggestMonthVsTypical = $0 { true } else { false } }
		#expect(Self.moment(.shape, report)?.detail == "$300.00, 0.1% more than your typical month.")
	}

	@Test func everyNameIsAReportFieldOrTheCopysOwn() {
		let report = Self.report()
		var names = Set(report.topCategories.map { ReportWords.category($0.name, labels: $0.labels) } + report.topPayees.map(\.name))
		names.formUnion(report.reachedGoals.map { $0.deleted ? "(deleted) \($0.name)" : $0.name })
		let fixed: Set = ["Everything else"]
		for redacted in [false, true] {
			for moment in Self.story(report, redacted: redacted).moments {
				guard case .ranking(let rows)? = moment.chart else { continue }
				for row in rows where moment.kind != .paidDown {
					#expect(names.contains(row.label) || fixed.contains(row.label), "\(row.label)")
				}
			}
		}
		#expect(Self.moment(.opening)?.line == report.budgetName)
	}

	@Test func anAbsentFigureWritesNoSentence() {
		var report = Self.report()
		report.biggestVsTypical = 5_600
		report.typicalMonth = nil
		report.funFacts = []
		report.noSpend.longest = nil
		for redacted in [false, true] {
			let text = Self.story(report, redacted: redacted).text.joined(separator: " ")
			#expect(!text.contains("longest run"), "\(text)")
			#expect(!text.contains("typical month $"), "\(text)")
		}
		#expect(Self.moment(.category, report)?.detail == "$430.00.")
		#expect(Self.moment(.quietDays, report)?.detail == "That's out of the 16 days from January 5 to December 31.")
	}

	@Test func aCountOfOneIsSingular() {
		var report = Self.report()
		report.funFacts = []
		report.topPayees = [WrappedPayee(payeeId: "market", name: "Market", total: 40_000, count: 1, share: 1_000)]
		report.noSpend = WrappedNoSpend(first: "2027-01-05", last: "2027-01-05", days: 1, evaluatedDays: 1, longest: WrappedStreak(start: "2027-01-05", days: 1), current: nil, dates: ["2027-01-05"])
		#expect(Self.moment(.quietDays, report)?.detail == "That's out of the 1 day in your budget, January 5. The longest run was 1 day, from January 5.")
		for redacted in [false, true] {
			let text = Self.story(report, redacted: redacted).text.joined(separator: " ")
			let plural = text.firstRange(of: /\b1 [a-z-]+s\b/)
			#expect(plural == nil, "\(plural.map { String(text[$0]) } ?? "")")
		}
	}

	@Test func percentagesAreTheCoresTenthsAndBasisPoints() {
		let format = Self.format
		#expect(WrappedWords.percent(430, format: format) == "43.0%")
		#expect(WrappedWords.percent(-3, format: format) == "\u{2212}0.3%")
		#expect(WrappedWords.signedPercent(553, format: format) == "+55.3%")
		#expect(WrappedWords.basisPoints(750, format: format) == "7.5%")
		#expect(WrappedWords.basisPoints(15_000, format: format) == "150%")
		#expect(WrappedWords.basisPoints(111_184, format: format) == "1,111.84%")
		#expect(Self.moneyFigures(in: "+1,111.84% vs 2026").isEmpty)
		#expect(!Self.moneyFigures(in: "Left over 1,111.84").isEmpty)
		var comma = format
		comma.decimalSeparator = ","
		#expect(WrappedWords.percent(430, format: comma) == "43,0%")
	}
}
