import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// Try Again belongs to the budget whose change failed, never to the one opened since.
@MainActor
struct RetryAfterSwitchTests {
	private let held = HeldFailureSession(name: "Household")
	private let other = HeldFailureSession(name: "Cabin")
	private let workspace: WorkspaceModel

	init() async {
		workspace = WorkspaceModel(library: TwoBudgetLibrary(budgets: [held, other]), format: MoneyFormat())
		await workspace.reopen(document: held.file)
		held.failures = 1
	}

	private static let ways: [@MainActor @Sendable (WorkspaceModel) async -> Void] = [
		{ await $0.perform(.setBudget(month: Month(year: 2026, month: 12), categoryId: "gas", amount: 1)) },
		{ workspace in await workspace.perform(.setBudget(month: Month(year: 2026, month: 12), categoryId: "gas", amount: 1), retry: { await workspace.perform(.resetHold(month: Month(year: 2026, month: 12))) }, inline: { _ in }) }
	]

	@Test(arguments: 0..<2)
	func aFailureThatLandsAfterAnotherBudgetOpenedHasNothingToTry(way: Int) async {
		held.holds = true
		let change = Task { await Self.ways[way](workspace) }
		await eventually { held.isHeld }
		await workspace.openDocument(other.file)
		held.release()
		await change.value
		#expect(workspace.alert != nil, "it still says the change failed")
		await workspace.retryFailedAction()
		#expect(other.commands.isEmpty && workspace.overview?.name == "Cabin")
	}

	@Test(arguments: 0..<2)
	func aTryAgainPressedAfterAnotherBudgetOpenedDoesNothingToIt(way: Int) async {
		await Self.ways[way](workspace)
		#expect(workspace.alert != nil)
		await workspace.closeBudget()
		await workspace.reopen(document: other.file)
		await workspace.retryFailedAction()
		#expect(other.commands.isEmpty)
	}

	@Test(arguments: 0..<2)
	func theSameBudgetLoadedAgainCanStillTryAgain(way: Int) async {
		await Self.ways[way](workspace)
		await workspace.closeBudget()
		await workspace.reopen(document: held.file)
		await workspace.retryFailedAction()
		#expect(held.commands.count == 1)
	}
}

private final class HeldFailureSession: BudgetSession, @unchecked Sendable {
	let name: String
	let canExport = true
	@Guarded var commands: [Command] = []
	@Guarded var failures = 0
	@Guarded var holds = false
	private let waiting = Locked<CheckedContinuation<Void, Never>?>(nil)

	init(name: String) { self.name = name }

	var file: URL { URL(filePath: "/tmp/\(name).veritas") }
	var isHeld: Bool { waiting.value != nil }

	func release() {
		holds = false
		waiting.value?.resume()
		waiting.set(nil)
	}

	func overview() async throws -> BudgetOverview { BudgetOverview(name: name, document: file, readOnly: nil, accountGroups: []) }
	func undo() async throws {}
	func redo() async throws {}
	func maintain() async throws {}
	func exportActualZip(to destination: URL, options: ActualExportOptions) async throws -> [AuditFinding] { [] }
	func observeChanges(_ changed: @escaping @Sendable () -> Void) async throws {}
	func close() async {}
	func perform(_ command: Command) async throws {
		if holds { await withCheckedContinuation { waiting.set($0) } }
		if failures > 0 {
			failures -= 1
			throw FfiError.Storage(message: "disk I/O error")
		}
		commands.append(command)
	}
}

private final class TwoBudgetLibrary: BudgetLibrary, @unchecked Sendable {
	let budgets: [HeldFailureSession]
	init(budgets: [HeldFailureSession]) { self.budgets = budgets }
	func newBudgetDirectory() -> URL { URL(filePath: "/tmp/budgets/new") }
	func open(document: URL) async throws -> any BudgetSession {
		guard let budget = budgets.first(where: { $0.file.lastPathComponent == document.lastPathComponent }) else { throw FfiError.Io(message: "no such budget") }
		return budget
	}
	func importActualZip(_ zip: URL, saveAs document: URL) async throws -> any BudgetSession { budgets[0] }
	func createBudget(_ budget: NewBudget, saveAs document: URL) async throws -> any BudgetSession { budgets[0] }
	func currencies() async throws -> [CurrencyOption] { FakeAmounts.currencies }
	func evaluateAmount(_ text: String, style: NumberStyle) async throws -> Int64 { try FakeAmounts.evaluate(text) }
}
