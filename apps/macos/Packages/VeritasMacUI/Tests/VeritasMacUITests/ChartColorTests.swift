import Foundation
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// The money colors the balance graph and the Sankey choose, read through
/// their seams rather than from screenshots.
struct ChartColorTests {
	/// ST-9.1 and ST-2: below zero, a liability is neutral and an asset is
	/// overspent red; above zero, every account is green.
	@Test func theBalanceGraphColorsBelowZeroByTheCoresPlacement() {
		#expect(BalanceGraph.belowLine(isLiability: true) == .init(token: .textPrimary, opacity: 1))
		#expect(BalanceGraph.belowArea(isLiability: true).token == .textPrimary)
		#expect(BalanceGraph.belowLine(isLiability: false).token == ColorToken.moneyOverspentFill.chartMark)
		#expect(BalanceGraph.belowArea(isLiability: false).token == .moneyOverspentFill)
		for isLiability in [true, false] {
			#expect(BalanceGraph.belowLine(isLiability: isLiability).token != ColorToken.moneyAvailableFill.chartMark)
		}
		#expect(BalanceGraph.aboveLine().token == ColorToken.moneyAvailableFill.chartMark, "green above zero for every account")
		#expect(BalanceGraph.aboveArea().token == .moneyAvailableFill)
	}

	/// ST-9.10: a loan is drawn upside down, so what it owes is above the drawn zero and what it's overpaid is below.
	@Test func aLoansColorsStayWithTheSignOfItsBalance() {
		let card = BalanceGraph.tones(isLiability: true, isLoan: false)
		let loan = BalanceGraph.tones(isLiability: true, isLoan: true)
		#expect(loan.above == card.below && loan.below == card.above)
		#expect(loan.above.line == BalanceGraph.belowLine(isLiability: true))
		#expect(loan.below.line == BalanceGraph.aboveLine())
		#expect(BalanceGraph.lineStop([0, 0], isLoan: true) == 1, "paid to exactly zero isn't overpaid")
		#expect(BalanceGraph.lineStop([1000, 0], isLoan: true) == 1 && BalanceGraph.lineStop([-20, -50], isLoan: true) == 0)
		#expect(BalanceGraph.lineStop([300, -100], isLoan: true) == 0.75)
		#expect(BalanceGraph.areaStop([300, -100], baseline: 0, isLoan: true) == 0.75)
		#expect(BalanceGraph.areaStop([1000, 600], baseline: 520, isLoan: true) == 1 && BalanceGraph.areaStop([-600, -1000], baseline: -520, isLoan: true) == 0)
	}

	/// ST-9.10's worked examples.
	@MainActor @Test(arguments: [
		(167, DebtChange(tenths: 167, way: .less), "16.7%", "less owed"),
		(-200, DebtChange(tenths: 200, way: .more), "20.0%", "more owed"),
		(1_000, DebtChange(tenths: 1_000, way: .less), "100.0%", "less owed"),
		(0, DebtChange(tenths: 0, way: .same), "0.0%", nil),
		(1_050, nil, nil, nil)
	] as [(Int64, DebtChange?, String?, String?)])
	func aLoansChangeSaysWhichWayTheDebtWent(tenths: Int64, debt: DebtChange?, figure: String?, direction: String?) {
		let format = MoneyFormat(locale: Locale(identifier: "en_US"))
		let history = BalanceHistory(
			points: [BalancePoint(date: "2026-03-04", balance: -3_000_000), BalancePoint(date: "2026-12-26", balance: -2_500_000)],
			change: BalanceChange(tenths: tenths, debt: debt)
		)
		let shown = BalanceGraph.shownChange(history, isLoan: true)
		#expect(shown?.figure == figure && shown?.direction == direction)
		let clause = [figure, direction].compactMap(\.self).joined(separator: " ")
		#expect(BalanceGraph.spokenRange(history, format: format, isLoan: true) == InterestWords.spokenOwed(from: ("Mar 4", -3_000_000), to: ("Dec 26", -2_500_000), change: clause.isEmpty ? nil : clause, format: format))
		#expect(BalanceGraph.shownChange(history, isLoan: false)?.direction == nil && BalanceGraph.shownChange(history, isLoan: false) != nil, "every other account keeps its signed figure")
	}

	@MainActor @Test(arguments: [(1_014, "+101.4%"), (-5, "-0.5%"), (0, "0.0%")] as [(Int64, String)])
	func theChangeFigureCarriesItsSignUnlessItIsZero(tenths: Int64, figure: String) {
		let history = BalanceHistory(points: [], change: BalanceChange(tenths: tenths, debt: nil))
		#expect(BalanceGraph.shownChange(history, isLoan: false)?.figure == figure)
	}

	/// ST-9.8's graph can start years ago, so "Mar 4" alone would read as this year.
	@MainActor @Test func theBalanceGraphNamesTheYearsWhenItsEndsAreInDifferentOnes() {
		let format = MoneyFormat(locale: Locale(identifier: "en_US"))
		#expect(BalanceGraph.ends(from: "2021-03-04", to: "2026-12-26") == ("Mar 4, 2021", "Dec 26, 2026"))
		#expect(BalanceGraph.ends(from: "2026-03-04", to: "2026-12-26") == ("Mar 4", "Dec 26"))
		let history = BalanceHistory(points: [BalancePoint(date: "2021-03-04", balance: 100_000), BalancePoint(date: "2026-12-26", balance: 75_000)], change: BalanceChange(tenths: -250, debt: nil))
		#expect(BalanceGraph.spokenRange(history, format: format) == "Balance from Mar 4, 2021, \(format.amount(100_000)), to Dec 26, 2026, \(format.amount(75_000)), -25.0%")
	}

	@Test func theBalanceGraphSpeaksEachDayWithItsBalance() {
		let format = MoneyFormat(locale: Locale(identifier: "en_US"))
		let spoken = BalanceGraph.spoken(BalancePoint(date: "2026-11-05", balance: 123_456), format: format)
		#expect(spoken == "Nov 5, 2026, \(format.amount(123_456))")
		#expect(RegisterRow.full("not a date") == "not a date")
	}

	@Test func sankeyGroupsTakeTheChartSeriesAndCategoriesTheirGroups() {
		let none = ReportLabels(hidden: false, archived: false, deleted: false, closedGoal: false, needsReview: false)
		func node(_ kind: SankeyNodeKind, _ id: String?, column: UInt8) -> SankeyNode {
			SankeyNode(key: SankeyNodeKey(kind: kind, id: id), name: id ?? "", value: 100, labels: none, count: 1, column: column)
		}
		let nodes = [
			node(.incomeCategory, "paycheck", column: 0),
			node(.income, nil, column: 1),
			node(.categoryGroup, "housing", column: 2),
			node(.categoryGroup, "everyday", column: 2),
			node(.categoryGroup, "personal", column: 2),
			node(.savings, nil, column: 2),
			node(.debtPaydown, nil, column: 2),
			node(.unallocated, nil, column: 2),
			node(.category, "rent", column: 3),
			node(.category, "groceries", column: 3),
			node(.category, "gas", column: 3),
			node(.category, "gifts", column: 3)
		]
		let flows = [(0, 1), (1, 2), (1, 3), (1, 4), (1, 5), (1, 6), (1, 7), (2, 8), (3, 9), (3, 10), (4, 11)]
			.map { SankeyFlow(from: UInt32($0.0), to: UInt32($0.1), value: 100) }
		let tokens = SankeyCanvas.tokens(for: SankeyReport(first: "2026-01", last: "2026-11", nodes: nodes, flows: flows))

		#expect(tokens.count == nodes.count)
		#expect(Array(tokens[2...4]) == Array(SankeyCanvas.groupTokens.prefix(3)), "groups take the palette in order")
		for skipped in [ColorToken.chartSeries2, .chartSeries3] {
			#expect(!SankeyCanvas.groupTokens.contains(skipped), "\(skipped) is too near income's blue or debt paydown's brown")
		}
		#expect(tokens[8] == tokens[2], "rent takes housing's color")
		#expect(tokens[9] == tokens[3] && tokens[10] == tokens[3], "groceries and gas take everyday's color")
		#expect(tokens[11] == tokens[4], "gifts take personal's color")
		#expect(tokens[0] == .moneyIncomeFill && tokens[1] == .moneyIncomeFill)
		#expect(tokens[5] == .chartSavings)
		#expect(tokens[6] == .chartDebtPaydown)
		#expect(tokens[7] == .chartUnallocated)
	}
}
