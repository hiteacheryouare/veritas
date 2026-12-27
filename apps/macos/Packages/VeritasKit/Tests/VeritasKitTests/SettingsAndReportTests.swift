import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// R-REL-3, R-REL-4, R-REL-2: backups, snapshots, the integrity report and the budget list.
@MainActor
struct SettingsAndReportTests {
	let local = InMemoryBudgetSettings()
	let budget = URL(filePath: "/tmp/budget", directoryHint: .isDirectory)

	@Test func theSavedBackupFolderIsHandedToTheCoreOnOpen() async throws {
		let session = MaintainedSession()
		try local.rememberBackupFolder(URL(filePath: "/Volumes/OneDrive/Backups"))
		let model = await opened(session)
		#expect(session.backupFolder?.path(percentEncoded: false) == "/Volumes/OneDrive/Backups")
		#expect(model.settings?.backup.folder != nil)
	}

	@Test func openingABudgetBacksUpOnceAndAnotherOpenTheSameDayDoesnt() async throws {
		// R-REL-4
		let session = MaintainedSession()
		try local.rememberBackupFolder(URL(filePath: "/backups"))
		let model = await opened(session)
		await model.settings?.daily.fire()?.value
		#expect(session.backups == 1)

		let again = await opened(session)
		await again.settings?.daily.fire()?.value
		#expect(session.backups == 1, "today's backup is already there")
	}

	@Test func backupsAreOnUntilTurnedOff() async throws {
		let session = MaintainedSession()
		try local.rememberBackupFolder(URL(filePath: "/backups"))
		local.setBackupSchedule(.off, for: budget)
		let model = await opened(session)
		await model.settings?.daily.fire()?.value
		#expect(session.backups == 0)
		#expect(InMemoryBudgetSettings().backupSchedule(for: budget) == .daily)
	}

	@Test func aFailedBackupShowsTheCoresProblemAndNeverAlerts() async throws {
		let session = MaintainedSession()
		session.backupProblem = "Can't write to /Volumes/OneDrive/Backups. Check that the folder exists."
		try local.rememberBackupFolder(URL(filePath: "/Volumes/OneDrive/Backups"))
		let model = await opened(session)
		await model.settings?.daily.fire()?.value
		await model.settings?.backUpNow()
		#expect(model.settings?.backup.lastProblem == session.backupProblem)
		#expect(model.alert == nil)
	}

	@Test func aManualBackupReturnsTheProblemItShows() async throws {
		let session = MaintainedSession()
		session.backupProblem = "Can't write to /Volumes/OneDrive/Backups. Check that the folder exists."
		try local.rememberBackupFolder(URL(filePath: "/Volumes/OneDrive/Backups"))
		let model = await opened(session)
		await model.settings?.daily.fire()?.value
		let problem = await model.settings?.backUpNow()
		#expect(problem == session.backupProblem)
	}

	@Test func aBackupThatWorksReturnsNoProblem() async throws {
		let session = MaintainedSession()
		try local.rememberBackupFolder(URL(filePath: "/Volumes/OneDrive/Backups"))
		let model = await opened(session)
		await model.settings?.daily.fire()?.value
		let problem = await model.settings?.backUpNow()
		#expect(problem == nil)
	}

	@Test func aProblemIsntAnnouncedWhenTheStatusCantBeRead() async throws {
		let session = MaintainedSession()
		try local.rememberBackupFolder(URL(filePath: "/Volumes/OneDrive/Backups"))
		let model = await opened(session)
		session.backupProblem = "Can't write to /Volumes/OneDrive/Backups. Check that the folder exists."
		session.statusFails = true
		let problem = await model.settings?.backUpNow()
		#expect(problem == nil)
	}

	@Test func backUpNowNeedsAFolder() async {
		let session = MaintainedSession()
		let model = await opened(session)
		await model.settings?.backUpNow()
		#expect(session.backups == 0)
	}

	@Test func restoringASnapshotReloadsTheList() async throws {
		let session = MaintainedSession()
		let model = await opened(session)
		let settings = try #require(model.settings)
		await settings.load()
		#expect(settings.snapshots.map(\.id) == ["s2", "s1"])
		await settings.restoreSnapshot(id: "s1")
		#expect(session.restored == ["s1"])
		#expect(settings.snapshots.first?.reason == .restore)
	}

	@Test func retentionChangesReachTheCore() async throws {
		let session = MaintainedSession()
		let model = await opened(session)
		let settings = try #require(model.settings)
		await settings.load()
		await settings.setRetention(Retention(hourly: 24, daily: 14, monthly: 6, operationDays: 7))
		#expect(session.savedRetention?.hourly == 24)
		#expect(settings.retention?.daily == 14)
	}

	/// The core forgets the retention when a budget closes, so a relaunch hands
	/// the kept one over before the first maintenance prunes the open snapshot.
	@Test func retentionSurvivesARelaunchAndReachesTheCoreBeforeMaintenance() async throws {
		let kept = Retention(hourly: 72, daily: 60, monthly: 24, operationDays: 90)
		let first = try #require(await opened(MaintainedSession()).settings)
		await first.setRetention(kept)

		let forgetful = MaintainedSession()
		let relaunched = try #require(await opened(forgetful).settings)
		#expect(forgetful.retentionAtMaintain == kept)
		await relaunched.load()
		#expect(relaunched.retention == kept)
	}

	@Test func aBudgetWhoseRetentionWasNeverChangedKeepsTheCoresDefault() async throws {
		let session = MaintainedSession()
		_ = await opened(session)
		#expect(session.savedRetention == nil)
	}

	@Test func theReportShowsTheBudgetsFindingsOnceTheCheckIsDone() async throws {
		let session = MaintainedSession()
		session.findings = [AuditFinding(check: .unpairedTransfer, detail: nil, table: "transactions", id: "t1", related: nil)]
		let model = await opened(session)
		model.showIntegrityReport()
		#expect(model.sheet == .integrityReport)
		var turns = 0
		while model.integrityReport == .budget(findings: nil), turns < 100 {
			await Task.yield()
			turns += 1
		}
		#expect(model.integrityReport == .budget(findings: session.findings))
	}

	@Test func anExportWithFindingsOpensTheReport() async {
		let session = MaintainedSession()
		session.exportFindings = [AuditFinding(check: .splitSumMismatch, detail: "Parts add up to 40.00", table: "transactions", id: "p1", related: nil)]
		let model = await opened(session)
		await model.exportActualZip(to: URL(filePath: "/tmp/out.zip"))
		#expect(model.integrityReport == .export(findings: session.exportFindings))
		#expect(model.sheet == .integrityReport)
	}

	@Test func aDamagedImportIsReportedWithoutABudget() async {
		let library = MaintainedLibrary(session: MaintainedSession())
		library.importError = .AuditFailed(violations: 3)
		let model = WorkspaceModel(library: library, localSettings: local, format: MoneyFormat())
		await model.importActualZip(URL(filePath: "/tmp/damaged.zip"))
		#expect(model.integrityReport == .refusedImport(problems: 3))
		#expect(model.phase == .empty)
	}

	@Test func theOpenPickerListsRecentBudgetsAndOpensOne() async throws {
		let session = MaintainedSession()
		let library = MaintainedLibrary(session: session)
		let recents = RecentBudgets(defaults: nil, locate: { _ in .here }, bookmarks: .none)
		recents.opened(name: "Household", document: URL(filePath: "/tmp/Household.veritas"))
		let model = WorkspaceModel(library: library, localSettings: local, recents: recents, format: MoneyFormat())
		model.showOpenPicker()
		#expect(model.isOpenPickerShown)
		let first = try #require(model.recents.entries.first)
		#expect(first.name == "Household")
		await model.openListedBudget(first)
		#expect(!model.isOpenPickerShown)
		#expect(model.phase == .open)
		#expect(library.opened == [first.document])
	}

	private func opened(_ session: MaintainedSession) async -> WorkspaceModel {
		let model = WorkspaceModel(library: MaintainedLibrary(session: session), localSettings: local, format: MoneyFormat())
		await model.reopen(document: budget)
		return model
	}
}

final class MaintainedSession: BudgetSession, @unchecked Sendable {
	let canExport = true
	@Guarded var backupFolder: URL?
	@Guarded var lastBackup: Date?
	@Guarded var backupProblem: String?
	@Guarded var statusFails = false
	@Guarded var backups = 0
	@Guarded var findings: [AuditFinding] = []
	@Guarded var exportFindings: [AuditFinding] = []
	@Guarded var restored: [String] = []
	@Guarded var savedRetention: Retention?
	@Guarded var retentionAtMaintain: Retention?
	@Guarded var snapshotList = [
		SnapshotInfo(id: "s2", takenAt: "2026-11-11T10:00:00Z", reason: .hourly),
		SnapshotInfo(id: "s1", takenAt: "2026-11-11T09:00:00Z", reason: .open)
	]

	func overview() async throws -> BudgetOverview {
		BudgetOverview(name: "Household", document: URL(filePath: "/tmp/budget", directoryHint: .isDirectory), readOnly: nil, accountGroups: [])
	}

	func undo() async throws {}
	func redo() async throws {}
	func maintain() async throws {
		retentionAtMaintain = savedRetention
	}
	func observeChanges(_ changed: @escaping @Sendable () -> Void) async throws {}
	func close() async {}

	func exportActualZip(to destination: URL, options: ActualExportOptions) async throws -> [AuditFinding] {
		exportFindings
	}

	func backupStatus() async throws -> BackupStatus {
		if statusFails { throw FakeFailure() }
		return BackupStatus(folder: backupFolder, lastAt: lastBackup, lastFile: nil, lastProblem: backupProblem)
	}

	func setBackupFolder(_ folder: URL?) async throws {
		backupFolder = folder
	}

	@Guarded var backedUpDays: Set<String> = []
	@Guarded var saved: (@Sendable () -> Void)?
	@Guarded var wroteNothing = false
	@Guarded private(set) var weeklyAsked: [Bool] = []

	func backUpNow(today: String) async throws {
		backups += 1
		backedUpDays.insert(today)
		if backupProblem != nil { throw FakeFailure() }
		lastBackup = .now
	}

	func backUpIfDue(today: String, weekly: Bool) async throws -> BackupOutcome {
		weeklyAsked.append(weekly)
		guard !backedUpDays.contains(today) else { return .notDue }
		if wroteNothing {
			backups += 1
			return .wroteNothing
		}
		try await backUpNow(today: today)
		return .backedUp
	}

	func observeSaves(_ saved: @escaping @Sendable () -> Void) async {
		self.saved = saved
	}

	func integrityFindings() async throws -> [AuditFinding]? {
		findings
	}

	func snapshots() async throws -> [SnapshotInfo] {
		snapshotList
	}

	func restoreSnapshot(id: String) async throws {
		restored.append(id)
		snapshotList.insert(SnapshotInfo(id: "s3", takenAt: "2026-11-11T11:00:00Z", reason: .restore), at: 0)
	}

	func retention() async throws -> Retention {
		savedRetention ?? Retention(hourly: 48, daily: 30, monthly: 12, operationDays: 30)
	}

	func setRetention(_ retention: Retention) async throws {
		savedRetention = retention
	}
}

final class MaintainedLibrary: BudgetLibrary, @unchecked Sendable {
	let session: MaintainedSession
	@Guarded var importError: FfiError?
	@Guarded var opened: [URL] = []

	init(session: MaintainedSession) {
		self.session = session
	}

	func open(document: URL) async throws -> any BudgetSession {
		opened.append(document)
		return session
	}

	func importActualZip(_ zip: URL, saveAs document: URL) async throws -> any BudgetSession {
		if let importError { throw importError }
		return session
	}

	func createBudget(_ budget: NewBudget, saveAs document: URL) async throws -> any BudgetSession {
		session
	}

	func currencies() async throws -> [CurrencyOption] { FakeAmounts.currencies }
	func evaluateAmount(_ text: String, style: NumberStyle) async throws -> Int64 { try FakeAmounts.evaluate(text) }
}

private struct FakeFailure: Error {}
