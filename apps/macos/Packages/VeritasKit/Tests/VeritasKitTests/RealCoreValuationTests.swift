import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// VT-10 and VT-22's Swift half against the real core on all-features: a
/// house valued twice moves net worth, and nothing Wrapped or Net Profit
/// calls spending or income. Wrapped's redacted story never shows E5.
@MainActor
struct RealCoreValuationTests {
	static let today = "2026-12-05"

	private struct Answers: Equatable {
		let expenses: Int64
		let totalIn: Int64
		let totalOut: Int64
	}

	private func answers(_ budget: RealBudget) async throws -> Answers {
		let report = try #require(await budget.workspace.report { try await $0.wrapped(year: 2026, today: Self.today) })
		let profit = try #require(await budget.workspace.report { try await $0.netProfit(first: Month(year: 2026, month: 1), last: Month(year: 2026, month: 12)) })
		return Answers(
			expenses: profit.total.expenses.total,
			totalIn: report.totalIn,
			totalOut: report.totalOut
		)
	}

	private func valuedHouse(_ budget: RealBudget) async throws {
		let house = try #require(try await budget.workspace.quietly {
			try await $0.createAccount(NewAccount(name: "House", kind: .property, startingBalance: 0), loan: nil)
		})
		let bought = TransactionDraft(
			id: nil, accountId: house, date: "2026-01-02", amount: 30_000_000, payeeId: nil, payeeName: nil, categoryId: nil,
			notes: nil, cleared: true, splits: []
		)
		#expect(await budget.workspace.perform(.addTransaction(transaction: bought)))
		#expect(await budget.workspace.perform(.setAssetValue(accountId: house, date: "2026-03-31", value: 32_000_000, note: nil, today: Self.today)))
		#expect(await budget.workspace.perform(.setAssetValue(accountId: house, date: "2026-10-31", value: 35_000_000, note: nil, today: Self.today)))
	}

	@Test func deletingTheOpeningValueSaysTheAmountThatStays() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let house = try #require(try await workspace.quietly {
				try await $0.createAccount(NewAccount(name: "House", kind: .property, startingBalance: 0), loan: nil)
			})
			for (date, value) in [("2026-03-31", 32_000_000), ("2026-10-31", 35_000_000)] as [(String, Int64)] {
				#expect(await workspace.perform(.setAssetValue(accountId: house, date: date, value: value, note: nil, today: Self.today)))
			}
			let model = AssetValuesModel(workspace: workspace, accountID: house, today: { Self.today })
			await model.load()
			let (opening, later) = (try #require(model.values.first), try #require(model.values.last))
			try #require(opening.opening && !later.opening)

			#expect(await model.delete(later) == AccountWords.deletedValue(startingBalance: nil, format: workspace.format))
			await workspace.undo()
			#expect(await model.delete(opening) == AccountWords.deletedValue(startingBalance: 32_000_000, format: workspace.format))
			let rows = try await RealCoreAccountsTests.allRows(workspace, .account(accountId: house))
			#expect(rows.contains { $0.startingBalance && $0.amount == 32_000_000 }, "the amount it says is the row it left")
			await workspace.undo()

			#expect(await model.delete(later) != nil)
			await model.load()
			#expect(await model.delete(opening) == AccountWords.deletedValue(startingBalance: nil, format: workspace.format), "nothing else depends on it, so nothing stays")
		}
	}

	@Test func aValuedHouseChangesNoSpendingOrIncomeAnswer() async throws {
		try await RealBudget.with { budget in
			let before = try await answers(budget)
			#expect(before.expenses > 0)
			try await valuedHouse(budget)
			let after = try await answers(budget)
			#expect(after == before, "VT-10: a valuation is never spending or income")
		}
	}

	@Test func wrappedShowsChangesInAssetValueOnlyWithAmounts() async throws {
		try await RealBudget.with { budget in
			let base = try #require(await budget.workspace.report { try await $0.wrapped(year: 2026, today: Self.today) })
			try await valuedHouse(budget)
			let report = try #require(await budget.workspace.report { try await $0.wrapped(year: 2026, today: Self.today) })
			#expect(report.changesInAssetValue - base.changesInAssetValue == 35_000_000, "VAL-4.4: the typed 300,000.00 row, then +20,000.00 and +30,000.00")
			let format = budget.workspace.format

			let plain = WrappedStory(report: report, format: format, redacted: false)
			let netWorth = try #require(plain.moments.first { $0.kind == .netWorth })
			#expect(netWorth.detail?.contains("Changes in asset value came to +\(format.currency(report.changesInAssetValue)).") == true, "\(String(describing: netWorth.detail))")

			let redacted = WrappedStory(report: report, format: format, redacted: true)
			let everything = redacted.moments.flatMap { moment in
				[moment.figure, moment.line, moment.detail, moment.spoken].compactMap(\.self)
			}
			#expect(!everything.contains { $0.contains("Changes in asset value") }, "E5 is never in the redacted story")
			#expect(!everything.contains { $0.contains(format.currency(report.changesInAssetValue)) })
		}
	}
}
