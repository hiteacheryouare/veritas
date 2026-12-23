import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// VT-10 and VT-22's Swift half against the real core on all-features: a
/// house valued twice moves net worth, and nothing the assistant or Wrapped
/// calls spending or income. Wrapped's redacted story never shows E5.
@MainActor
struct RealCoreValuationTests {
	static let today = "2026-12-05"

	private func context(_ budget: RealBudget) throws -> AssistantContext {
		AssistantContext(queries: try #require(budget.workspace.readOnlyQueries), format: budget.workspace.format, today: Self.today)
	}

	private struct Answers: Equatable {
		let spendingThisYear: String
		let spendingLastMonth: String
		let incomeThisYear: String
		let totalIn: Int64
		let totalOut: Int64
	}

	private func answers(_ budget: RealBudget) async throws -> Answers {
		let context = try context(budget)
		let report = try #require(await budget.workspace.report { try await $0.wrapped(year: 2026, today: Self.today) })
		return Answers(
			spendingThisYear: try await SpendingTool(context: context).call(arguments: .init(period: "this year")),
			spendingLastMonth: try await SpendingTool(context: context).call(arguments: .init(period: "last month")),
			incomeThisYear: try await IncomeTool(context: context).call(arguments: .init(period: "this year")),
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

	@Test func aValuedHouseChangesNoSpendingOrIncomeAnswer() async throws {
		try await RealBudget.with { budget in
			let before = try await answers(budget)
			#expect(before.spendingThisYear.hasPrefix("Spending, 2026: "), "\(before.spendingThisYear)")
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
