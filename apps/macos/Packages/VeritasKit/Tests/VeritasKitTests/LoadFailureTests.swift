import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

@MainActor
struct LoadFailureTests {
	private let storage = FfiError.Storage(message: "disk I/O error")

	@Test func theSameFailureTwicePointsToTheBudgetCheck() {
		let first = LoadFailure(storage, loading: .budget)
		#expect(!first.pointsToBudgetCheck)
		#expect(LoadFailure(storage, loading: .budget, after: first).pointsToBudgetCheck)
		#expect(!LoadFailure(FfiError.Overflow, loading: .budget, after: first).pointsToBudgetCheck, "a different failure starts over")
	}

	@Test(arguments: [
		"can't open /Users/robin/Documents/Cedar.veritas",
		"the envelope \"Cedar trip\" has no group",
		"can't read Documents/Cedar.veritas",
		"no payee named Cedar Hardware",
		"the parts add up to 4,512.75 of 4,600.00"
	])
	func copiedDetailsHoldNothingOfThePersons(message: String) {
		let details = LoadFailure(FfiError.Internal(message: message), loading: .accounts).details
		for secret in ["Cedar", "Hardware", "robin", "4,512", "4,600", "trip"] { #expect(!details.contains(secret), "\(details)") }
	}

	@Test func theTechnicalReasonIsKept() {
		#expect(LoadFailure(storage, loading: .rules).details.contains("disk i-o error"))
	}

	@Test func aFailedReadNeverSaysAChangeWasntSaved() async {
		let model = WorkspaceModel(library: AccountsFakeLibrary(session: AccountsFakeSession()), format: MoneyFormat())
		await model.importActualZip(URL(filePath: "/tmp/a.zip"))
		let storage = storage
		_ = await model.report { _ -> Int in throw storage }
		#expect(model.alert?.title == ErrorPresentation(storage, during: .read).alertTitle)
		let before = model.changeCount
		await model.retryFailedAction()
		#expect(model.changeCount == before + 1, "Try Again reads the page again")
	}

	@Test func aPageThatSaysWhyItCantLoadHasNoAlertOverIt() async {
		let model = WorkspaceModel(library: AccountsFakeLibrary(session: AccountsFakeSession()), format: MoneyFormat())
		await model.importActualZip(URL(filePath: "/tmp/a.zip"))
		let storage = storage
		_ = await model.report { _ -> Int in throw storage }
		model.pageFails(true)
		#expect(model.alert == nil)
		_ = await model.report { _ -> Int in throw storage }
		#expect(model.alert == nil)
		model.present(storage)
		#expect(model.alert != nil, "a change that didn't save still says so")
		model.alert = nil
		model.pageFails(true)
		model.go(to: .screen(.bills))
		_ = await model.report { _ -> Int in throw storage }
		#expect(model.alert != nil, "the page that failed doesn't speak for the next one")
	}

	@Test func theUpgradeAndTheFirstAssignmentSayWhyTheyCantLoadAndTryAgain() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let upgrade = UpgradeModel(workspace: workspace, offering: false), assign = AssignModel(workspace: workspace)
			workspace.sampleReadFailure = .Storage(message: "disk")
			await upgrade.load()
			await assign.load()
			#expect(upgrade.failure != nil && upgrade.suggestions == nil)
			#expect(assign.failure != nil && assign.sheet == nil && assign.rows.isEmpty)
			#expect(workspace.alert == nil, "said once, where it happened")
			workspace.sampleReadFailure = nil
			await upgrade.load()
			await assign.load()
			#expect(upgrade.failure == nil && upgrade.suggestions != nil)
			#expect(assign.failure == nil && assign.sheet != nil && !assign.rows.isEmpty)
		}
	}

	@Test func aDialogThatCantReadTheEnvelopesKeepsTryAgainAndCantClose() async {
		let session = AccountsFakeSession()
		session.monthFailure = storage
		let model = WorkspaceModel(library: AccountsFakeLibrary(session: session), format: MoneyFormat())
		await model.importActualZip(URL(filePath: "/tmp/a.zip"))
		let closer = BudgetSplitModel(workspace: model, job: .close, categoryID: "groceries", name: "Groceries")
		await closer.open()
		#expect(closer.failure != nil)
		await closer.refresh()
		#expect(closer.split != nil && closer.failure != nil, "reading the balance doesn't hide what's still missing")
		#expect(!closer.canSave)
		session.monthFailure = nil
		await closer.open()
		#expect(closer.failure == nil && closer.isReady)
	}
}

private extension ErrorPresentation {
	var alertTitle: String? {
		if case .alert(let alert) = self { alert.title } else { nil }
	}
}
