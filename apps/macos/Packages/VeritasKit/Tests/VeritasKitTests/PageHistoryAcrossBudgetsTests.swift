import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// Go › Back and Forward when another budget takes the window, through the
/// real core: New Budget and File › Import each start the history over, and
/// a relaunched window remembers none of the last one's.
@MainActor
@Suite(.serialized)
struct PageHistoryAcrossBudgetsTests {
	private static let fresh = NewBudget(
		name: "Second Household", currencyCode: "USD", numberStyle: .commaDot,
		accounts: [StartingAccount(name: "Wallet", type: .cash, balance: 50_000)],
		hasRetirementPlan: false, hasHealthSavingsAccount: false
	)

	private func walk(_ workspace: WorkspaceModel) throws {
		let account = try #require(workspace.overview?.accounts.first).id
		workspace.go(to: .screen(.budget))
		workspace.go(to: .account(id: account))
		workspace.go(to: .screen(.bills))
		workspace.go(to: .screen(.goals))
		workspace.goBack()
		try #require(workspace.canGoBack && workspace.canGoForward, "the walk left steps both ways")
	}

	@Test func aNewBudgetMadeOverAnOpenOneStartsWithNoHistory() async throws {
		try await RealBudget.with("small") { budget in
			let workspace = budget.workspace
			let first = try budget.document
			try walk(workspace)

			await workspace.createBudget(Self.fresh)

			try #require(workspace.phase == .open, "the new budget opened: \(String(describing: workspace.alert))")
			#expect(try budget.document != first)
			#expect(!workspace.canGoBack, "Back would show \(workspace.backHistory)")
			#expect(!workspace.canGoForward, "Forward would show \(workspace.forwardHistory)")
			workspace.go(to: .screen(.bills))
			workspace.goBack()
			#expect(workspace.overview?.document != first, "Back stays in the new budget")
		}
	}

	@Test func anImportOverAnOpenBudgetStartsWithNoHistory() async throws {
		try await RealBudget.with("small") { budget in
			let workspace = budget.workspace
			let first = try budget.document
			try walk(workspace)

			await workspace.importActualZip(RealBudget.fixture("all-features"))

			try #require(workspace.phase == .open, "the import opened: \(String(describing: workspace.alert))")
			#expect(try budget.document != first)
			#expect(!workspace.canGoBack, "Back would show \(workspace.backHistory)")
			#expect(!workspace.canGoForward, "Forward would show \(workspace.forwardHistory)")
		}
	}

	/// The relaunched window shows the page it was on and the budget it had,
	/// the way WorkspaceWindow's `.task` restores them.
	@Test func aRelaunchedWindowHasNoHistoryFromTheLastLaunch() async throws {
		try await RealBudget.with("small") { budget in
			let document = try budget.document
			try walk(budget.workspace)
			let shown = budget.workspace.destination
			await budget.workspace.closeBudget()

			let scratch = budget.budgets
			let relaunched = WorkspaceModel(
				library: budget.library, format: MoneyFormat(),
				panels: ScratchPanels(folder: scratch.appending(path: "Documents", directoryHint: .isDirectory)),
				preferences: InMemoryDefaults()
			)
			relaunched.go(to: shown)
			#expect(await relaunched.restore(document: document))
			#expect(relaunched.destination == shown)
			#expect(!relaunched.canGoBack, "Back would show \(relaunched.backHistory)")
			#expect(!relaunched.canGoForward)
			relaunched.go(to: .screen(.budget))
			relaunched.goBack()
			#expect(relaunched.destination == shown, "the only step back is the page it opened on")
			await relaunched.closeBudget()
		}
	}
}
