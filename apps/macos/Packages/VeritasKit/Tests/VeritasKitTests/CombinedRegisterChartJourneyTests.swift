import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// The combined registers' balance graph as the screen loads it (ST-12.8):
/// the line ends at the balance the header shows, in every scope.
@MainActor
struct CombinedRegisterChartJourneyTests {
	private static let today = "2026-12-21"

	private func chart(_ workspace: WorkspaceModel, _ register: CombinedRegister) async throws -> (last: Int64, header: Int64) {
		let model = RegisterModel(workspace: workspace, scope: register.scope)
		await model.load()
		let history = try #require(model.history, "\(register.title) has a graph")
		let last = try #require(history.points.last)
		#expect(last.date == Self.today, "\(register.title): the default range ends today")
		#expect(history.change == nil, "\(register.title): no percentage on a sum that can cross zero")
		return (last.balance, try #require(model.totals).balance)
	}

	private func add(_ workspace: WorkspaceModel, payee: String, amount: String, on day: Int) async throws {
		let editor = TransactionEditorModel(workspace: workspace, accountID: nil)
		await editor.load()
		editor.accountID = RealCoreAccountsTests.savings
		editor.typePayee(payee)
		editor.typeAmount(amount)
		editor.date = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: day)))
		#expect(await editor.save())
	}

	@Test func theLineEndsAtTheHeadersBalanceInEveryScope() async throws {
		try await AppClock.$override.withValue(AppClock(day: Self.today)) {
			try await RealBudget.with { budget in
				try await add(budget.workspace, payee: "Paid today", amount: "12.34", on: 21)
				for register in [CombinedRegister.onBudget, .offBudget, .all] {
					let (last, header) = try await chart(budget.workspace, register)
					#expect(last == header, "\(register.title)")
				}
			}
		}
	}

	/// A postdated cheque counts in the header's balance today, as it does in
	/// Actual, while the graph's default range stops at today. ST-12.8: the
	/// two differ by exactly the rows dated after the range.
	@Test func aRowDatedAfterTodayLeavesTheLineShortOfTheHeaderByExactlyThatRow() async throws {
		try await AppClock.$override.withValue(AppClock(day: Self.today)) {
			try await RealBudget.with { budget in
				let (before, _) = try await chart(budget.workspace, .all)
				try await add(budget.workspace, payee: "Postdated rent", amount: "400.00", on: 28)
				let (last, header) = try await chart(budget.workspace, .all)
				#expect(last == before, "the line ends at today's balance, before the cheque")
				#expect(header - last == -40_000, "the 400.00 cheque is an outflow, so the header is that much lower: graph ends at \(last), header shows \(header)")
			}
		}
	}
}
