import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// docs/finance/to-budget.md TB-11: the hero's stats and allocation bar, from the core's figures.
struct ToBudgetHeroTests {
	private let november = Month(year: 2026, month: 11)
	private let format = MoneyFormat()

	private func group(_ id: String, _ name: String, _ budgeted: Int64, hidden: Bool = false) -> EnvelopeGroup {
		EnvelopeGroup(id: id, name: name, isIncome: false, hidden: hidden, budgeted: budgeted, spent: 0, available: 0, envelopes: [])
	}

	private func segment(_ kind: AllocationKind, _ label: String, _ amount: Int64, weight: Int64? = nil, id: String? = nil) -> AllocationSegment {
		AllocationSegment(kind: kind, groupId: id, label: label, amount: amount, weight: weight ?? amount)
	}

	private func sheet(
		income: Int64 = 0, fromLast: Int64 = 0, overspent: Int64 = 0, held: Int64 = 0, toBudget: Int64 = 0,
		budgetedTotal: Int64 = 0, allocation: [AllocationSegment] = []
	) -> BudgetMonth {
		BudgetMonth(
			month: november, firstMonth: Month(year: 2026, month: 1), lastMonth: Month(year: 2026, month: 12),
			toBudget: toBudget, toBudgetTone: .neutral, income: income, fromLastMonth: fromLast, overspentLastMonth: overspent,
			budgeted: -budgetedTotal, forNextMonth: held, spent: 0, available: 0, groups: [], oldScaleNotice: nil,
			availableFunds: income + fromLast, budgetedTotal: budgetedTotal, allocation: allocation
		)
	}

	/// TB-11 example A.
	@Test func exampleAShowsFourStatsAndSixStretches() {
		let allocation = [
			segment(.group, "Bills", 250_000, id: "bills"), segment(.group, "Everyday", 150_000, id: "everyday"),
			segment(.group, "Fun", 30_000, id: "fun"), segment(.group, "Old (hidden)", 10_000, id: "old"),
			segment(.held, "Held for next month", 40_000), segment(.toBudget, "To Budget", 100_000)
		]
		let hero = ToBudgetHero(sheet: sheet(income: 500_000, fromLast: 100_000, overspent: -20_000, held: 40_000, toBudget: 100_000, budgetedTotal: 440_000, allocation: allocation), format: format)
		#expect(hero.stats.map(\.title) == ["Available funds", "Overspent in October", "Budgeted", "Held for next month"])
		#expect(hero.stats.map(\.value) == [format.currency(600_000), format.currency(-20_000), format.currency(440_000), format.currency(40_000)])
		#expect(hero.stats[0].help == "Income \(format.currency(500_000)), From last month \(format.currency(100_000))")
		#expect(hero.entries.map(\.label) == ["Bills", "Everyday", "Fun", "Old (hidden)", "Held for next month", "To Budget"])
		#expect(hero.entries.map(\.weight).reduce(0, +) == 580_000)
		#expect(hero.spoken == "Bills \(format.currency(250_000)), Everyday \(format.currency(150_000)), Fun \(format.currency(30_000)), Old (hidden) \(format.currency(10_000)), Held for next month \(format.currency(40_000)), To Budget \(format.currency(100_000))")
	}

	@Test func overspentAndHeldStatsShowOnlyWhenThereIsSomethingToSay() {
		let hero = ToBudgetHero(sheet: sheet(income: 300_000, budgetedTotal: 300_000, allocation: [segment(.group, "Bills", 300_000, id: "bills")]), format: format)
		#expect(hero.stats.map(\.title) == ["Available funds", "Budgeted"])
	}

	/// TB-11 example B: the bar draws the core's weights as sent, and the legend keeps the true amounts.
	@Test func exampleBDrawsTheWeightsAndEndsTheLegendWithTheAmountOver() {
		let allocation = [
			segment(.group, "Bills", 250_000, weight: 250_000, id: "bills"), segment(.group, "Fun", 100_000, weight: 50_000, id: "fun"),
			segment(.over, "Overbudgeted", 50_000, weight: 0)
		]
		let hero = ToBudgetHero(sheet: sheet(income: 300_000, toBudget: -50_000, budgetedTotal: 350_000, allocation: allocation), format: format)
		#expect(hero.entries.last?.spoken == "Overbudgeted \(format.currency(50_000))")
		#expect(hero.entries[1].spoken == "Fun \(format.currency(100_000))")
		#expect(hero.barEntries.map(\.label) == ["Bills", "Fun"])
		#expect(hero.barEntries.map(\.weight) == [250_000, 50_000])
	}

	/// TB-11 example G: a negative group is a legend line with no width, and what is cut draws nothing.
	@Test func exampleGKeepsTheReducedByLineAndDropsZeroWeightFromTheBar() {
		let allocation = [
			segment(.group, "Bills", 20_000, weight: 16_000, id: "bills"), segment(.toBudget, "To Budget", 1_000, weight: 0),
			segment(.reduced, "Reduced by", 5_000, weight: 0)
		]
		let hero = ToBudgetHero(sheet: sheet(income: 16_000, toBudget: 1_000, budgetedTotal: 15_000, allocation: allocation), format: format)
		#expect(hero.entries.last?.spoken == "Reduced by \(format.currency(5_000))")
		#expect(hero.barEntries.map(\.label) == ["Bills"])
		#expect(hero.entries.map(\.position) == [0, 1, 2], "a shade stays with its entry in the bar and the legend")
	}

	/// TB-11 example F: the amount over shows with nothing budgeted or held.
	@Test func exampleFShowsTheAmountOverAlone() {
		let hero = ToBudgetHero(sheet: sheet(income: 100_000, overspent: -150_000, toBudget: -50_000, allocation: [segment(.over, "Overbudgeted", 50_000, weight: 0)]), format: format)
		#expect(hero.entries.map(\.spoken) == ["Overbudgeted \(format.currency(50_000))"])
		#expect(hero.barEntries.isEmpty)
	}

	@Test func theAvailableFundsStatSaysWhereTheFigureCameFrom() {
		let hero = ToBudgetHero(sheet: sheet(income: 500_000, fromLast: 100_000), format: format)
		#expect(hero.stats[0].help == "Income \(format.currency(500_000)), From last month \(format.currency(100_000))")
	}

	/// TB-11 example D: money carried in and nothing budgeted is one stretch.
	@Test func exampleDIsOneStretch() {
		let hero = ToBudgetHero(sheet: sheet(fromLast: 80_000, toBudget: 80_000, allocation: [segment(.toBudget, "To Budget", 80_000)]), format: format)
		#expect(hero.stats.first?.value == format.currency(80_000))
		#expect(hero.barEntries.count == 1)
	}

	/// TB-11 example E: no bar when nothing is budgeted, held or left.
	@Test func anEmptyMonthHasNoBar() {
		#expect(ToBudgetHero(sheet: sheet(), format: format).entries.isEmpty)
	}
}

struct BarSnapTests {
	private let november = Month(year: 2026, month: 11)

	@Test func coveringAnOverspentEnvelopeGlowsOnce() {
		#expect(BarSnap.plays(from: .init(month: november, overspent: true), to: .init(month: november, overspent: false)))
		#expect(!BarSnap.plays(from: .init(month: november, overspent: false), to: .init(month: november, overspent: true)))
		#expect(!BarSnap.plays(from: .init(month: november, overspent: false), to: .init(month: november, overspent: false)))
	}

	@Test func movingToAnotherMonthNeverGlows() {
		let december = Month(year: 2026, month: 12)
		#expect(!BarSnap.plays(from: .init(month: november, overspent: true), to: .init(month: december, overspent: false)))
	}
}
