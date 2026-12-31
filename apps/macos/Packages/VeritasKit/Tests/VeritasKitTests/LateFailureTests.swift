import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// Calls that fail after the window has moved on, or while it's busy with a conflict.
@MainActor
struct LateFailureTests {
	private let session = LateSession()
	private let workspace: WorkspaceModel

	init() async {
		workspace = WorkspaceModel(library: LateLibrary(session: session), format: MoneyFormat(), maintenanceInterval: .milliseconds(5), checkingInterval: .milliseconds(5))
		await workspace.openDocument(session.file)
	}

	@Test(arguments: ["actual", "csv"])
	func anExportThatFailsBecauseItsBudgetClosedSaysNothing(kind: String) async throws {
		try #require(workspace.phase == .open)
		let export = Task {
			if kind == "csv" { _ = await workspace.prepareCsvExport() } else { _ = await workspace.prepareActualExport() }
		}
		await eventually { session.export.isWaiting }
		await workspace.closeBudget()
		session.export.release()
		await export.value
		#expect(workspace.alert == nil, "\(String(describing: workspace.alert))")
	}

	@Test func aCheckThatFailsDuringAConflictIsMadeAgainAfterIt() async throws {
		try #require(workspace.phase == .open && workspace.conflict != nil)
		let keeping = Task { await workspace.keep(.thisMac) }
		await eventually { session.resolution.isWaiting }
		session.failsMaintain = true
		await eventually { session.maintainFailures > 0 }
		session.failsMaintain = false
		// The next check starts only once the window is done with the failed one.
		let before = session.maintained
		await eventually { session.maintained > before }
		session.conflict = nil
		session.resolution.release()
		await keeping.value

		let checked = session.maintained
		await eventually { session.maintained > checked + 1 }
		#expect(session.maintained > checked + 1, "maintenance goes on for the rest of the session")
		#expect(workspace.alert == nil)
		await workspace.closeBudget()
	}

	private static let notAdded = ErrorAlert(
		title: "We couldn't add auto-posted transactions or interest",
		message: "Your balances may be missing some of them. We'll try again every few minutes while this budget is open, and add them as soon as we can."
	)

	@Test func aCheckThatCantRunSaysWhatItLeftOut() async throws {
		try #require(workspace.alert == nil)
		session.failsMaintain = true
		await eventually { workspace.alert != nil }
		#expect(workspace.alert == Self.notAdded)
		await workspace.closeBudget()
		workspace.alert = nil

		await workspace.openDocument(session.file)
		try #require(workspace.phase == .open)
		#expect(workspace.alert == Self.notAdded, "the check on opening says the same")
		await workspace.closeBudget()
	}

	/// It is tried every few minutes, and an alert each time would never let anyone work.
	@Test func aCheckThatKeepsFailingAlertsOnceUntilOneWorks() async throws {
		session.failsMaintain = true
		await eventually { workspace.alert != nil }
		workspace.alert = nil
		let failed = session.maintainFailures
		await eventually { session.maintainFailures > failed + 3 }
		#expect(workspace.alert == nil, "the same failure is said once")

		session.failsMaintain = false
		let worked = session.maintained
		await eventually { session.maintained > worked + 1 }
		session.failsMaintain = true
		await eventually { workspace.alert != nil }
		#expect(workspace.alert == Self.notAdded, "one worked in between")
		await workspace.closeBudget()
		workspace.alert = nil

		await workspace.openDocument(session.file)
		#expect(workspace.alert == Self.notAdded, "opening it says so")
		workspace.alert = nil
		let again = session.maintainFailures
		await eventually { session.maintainFailures > again + 3 }
		#expect(workspace.alert == nil, "and the checks after it don't")
		await workspace.closeBudget()
	}

	/// Another problem is news, and the same one with other details isn't.
	@Test func aCheckThatFailsAnotherWayAlertsOnceForThatToo() async throws {
		session.failsMaintain = true
		await eventually { workspace.alert != nil }
		#expect(workspace.alert == Self.notAdded)
		for error in [FfiError.Io(message: "the disk is full"), .Internal(message: "row 12"), .Internal(message: "row 13"), .Storage(message: "database is locked")] {
			workspace.alert = nil
			let isNew = switch error { case .Io, .Internal(message: "row 12"): true; default: false }
			session.failure = error
			let failed = session.maintainFailures
			await eventually { session.maintainFailures > failed + 3 }
			#expect((workspace.alert != nil) == isNew, "\(error)")
		}
		await workspace.closeBudget()
	}

	@Test func aCheckThatStillFailsAsAConflictIsSettledIsHeardOnceItIs() async throws {
		let keeping = Task { await workspace.keep(.thisMac) }
		await eventually { session.resolution.isWaiting }
		session.failsMaintain = true
		await eventually { session.maintainFailures > 1 }
		#expect(workspace.alert == nil, "the choice is still being made")
		session.conflict = nil
		session.resolution.release()
		await keeping.value
		#expect(workspace.alert == Self.notAdded)
		await workspace.closeBudget()
	}

	@Test func anExportThatFailsDuringAConflictSaysSoAfterIt() async throws {
		let export = Task { _ = await workspace.prepareActualExport() }
		await eventually { session.export.isWaiting }
		let keeping = Task { await workspace.keep(.thisMac) }
		await eventually { session.resolution.isWaiting }
		session.export.release()
		await export.value
		#expect(workspace.alert == nil)
		session.conflict = nil
		session.resolution.release()
		await keeping.value
		#expect(workspace.alert?.title == "This budget is closed", "\(String(describing: workspace.alert))")
		await workspace.closeBudget()
	}

	@Test func aCheckThatFailsBecauseTheOtherVersionWasKeptSaysNothing() async throws {
		let other = LateSession()
		other.conflict = nil
		session.replacement = other
		let keeping = Task { await workspace.keep(.other) }
		await eventually { session.resolution.isWaiting }
		session.failsMaintain = true
		await eventually { session.maintainFailures > 0 }
		session.resolution.release()
		await keeping.value
		try #require(workspace.phase == .open && workspace.conflict == nil)
		#expect(workspace.alert == nil, "\(String(describing: workspace.alert))")
		await workspace.closeBudget()
	}
}

private final class Pause: Sendable {
	private let waiting = Locked<CheckedContinuation<Void, Never>?>(nil)
	var isWaiting: Bool { waiting.value != nil }
	func wait() async { await withCheckedContinuation { waiting.set($0) } }
	func release() {
		let held = waiting.value
		waiting.set(nil)
		held?.resume()
	}
}

private final class LateSession: BudgetSession, @unchecked Sendable {
	let canExport = true
	let file = URL(filePath: "/tmp/Household.veritas")
	let export = Pause()
	let resolution = Pause()
	@Guarded var failsMaintain = false
	@Guarded var failure = FfiError.Storage(message: "database is locked")
	@Guarded var maintained = 0
	@Guarded var replacement: LateSession?
	@Guarded var maintainFailures = 0
	@Guarded var conflict: DocumentConflict? = {
		let version = ConflictVersion(side: .thisMac, device: "Test Mac", fileName: nil, savedAt: nil, transactions: 1)
		return DocumentConflict(name: "Household", thisMac: version, other: version, folder: URL(filePath: "/tmp"), setAsideName: "Household 2", watchesFolder: true)
	}()

	func overview() async throws -> BudgetOverview {
		BudgetOverview(name: "Household", document: file, readOnly: nil, conflict: conflict, accountGroups: [])
	}
	func undo() async throws {}
	func redo() async throws {}
	func maintain() async throws {
		if failsMaintain {
			maintainFailures += 1
			throw failure
		}
		maintained += 1
	}
	func exportActualZip(to destination: URL, options: ActualExportOptions) async throws -> [AuditFinding] { [] }
	func observeChanges(_ changed: @escaping @Sendable () -> Void) async throws {}
	func close() async {}
	func perform(_ command: Command) async throws {}

	func actualExportReview(hasStatementPages: Bool) async throws -> ActualExportReview {
		await export.wait()
		throw FfiError.Invalid(message: "This budget is closed.")
	}

	func exportCsv(today: String) async throws -> ExportedFile {
		await export.wait()
		throw FfiError.Invalid(message: "This budget is closed.")
	}
}

private struct LateLibrary: BudgetLibrary {
	let session: LateSession
	func newBudgetDirectory() -> URL { session.file }
	func open(document: URL) async throws -> any BudgetSession { session }
	func importActualZip(_ zip: URL, saveAs document: URL) async throws -> any BudgetSession { session }
	func createBudget(_ budget: NewBudget, saveAs document: URL) async throws -> any BudgetSession { session }
	func currencies() async throws -> [CurrencyOption] { FakeAmounts.currencies }
	func evaluateAmount(_ text: String, style: NumberStyle) async throws -> Int64 { try FakeAmounts.evaluate(text) }
	func resolveConflict(in session: any BudgetSession, keeping side: ConflictSide, setAsideAt: URL?) async throws -> ConflictResolution {
		await self.session.resolution.wait()
		return ConflictResolution(session: self.session.replacement ?? session)
	}
}
