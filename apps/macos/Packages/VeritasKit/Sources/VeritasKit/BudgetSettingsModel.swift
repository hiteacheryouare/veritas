import Foundation
import Observation
import VeritasCore

/// Settings for the open budget: backups (R-REL-4) and snapshots (R-REL-3).
@MainActor
@Observable
public final class BudgetSettingsModel {
	public private(set) var backup = BackupStatus.none
	public private(set) var schedule = BackupSchedule.daily
	/// Where this budget's backups go: its own folder, else the Mac's default.
	public private(set) var folderState = BackupFolderState.none
	/// The budget has a folder of its own, not the Mac's default.
	public private(set) var hasOwnFolder = false
	/// The Mac's default folder, which every budget without one of its own uses.
	public private(set) var defaultFolder: URL?
	public private(set) var snapshots: [SnapshotInfo] = []
	public private(set) var retention: Retention?
	public private(set) var isBackingUp = false
	public private(set) var isRestoring = false
	/// The backup status has been read at least once, so "no folder" is
	/// known and not just not loaded yet.
	public private(set) var hasLoadedBackup = false
	/// Runs each time the last backup's outcome is read.
	@ObservationIgnored var onBackupRead: ((BackupStatus) -> Void)?

	@ObservationIgnored private let session: any BudgetSession
	@ObservationIgnored private let local: any LocalBudgetSettings
	@ObservationIgnored private let budget: URL
	@ObservationIgnored private let report: (any Error) -> Void
	@ObservationIgnored private(set) var daily: DailyBackup!

	init(
		session: any BudgetSession,
		local: any LocalBudgetSettings,
		budget: URL,
		today: @escaping @Sendable () -> String = { WorkspaceModel.today() },
		now: @escaping @Sendable () -> Date = { Date() },
		report: @escaping (any Error) -> Void
	) {
		self.session = session
		self.local = local
		self.budget = budget
		self.report = report
		schedule = local.backupSchedule(for: budget)
		daily = DailyBackup(today: today, now: now, scope: { [local, budget] in Self.scope(local, budget) }) { [weak self] day in
			await self?.backUpIfDue(on: day) ?? .notAttempted
		}
		refreshFolderState()
	}

	/// Backups are on and this budget has nowhere to put them: neither a
	/// folder of its own nor the Mac's default, as when onboarding's step was skipped.
	public var needsBackupFolder: Bool {
		hasLoadedBackup && folderState == .none && schedule != .off
	}

	/// Where choosing a folder from the banner goes: the budget's own folder if it has one, else the default.
	public func chooseFolderFromBanner(_ folder: URL) async {
		if hasOwnFolder {
			await chooseBackupFolder(folder)
		} else {
			await chooseDefaultBackupFolder(folder)
		}
	}

	/// Backups are on and the folder that was chosen can't be reached, such as an unplugged drive.
	public var folderIsUnavailable: Bool {
		hasLoadedBackup && folderState == .unavailable && schedule != .off
	}

	private func refreshFolderState() {
		folderState = local.backupFolderState(for: budget)
		hasOwnFolder = local.hasChosenOwnBackupFolder(for: budget)
		defaultFolder = local.backupFolder()
	}

	/// The folder and schedule a day's backup is settled for, read from the
	/// Mac's settings, which every window shares.
	nonisolated private static func scope(_ local: any LocalBudgetSettings, _ budget: URL) -> String {
		"\(local.backupFolderState(for: budget).url?.path(percentEncoded: false) ?? "")|\(local.backupSchedule(for: budget).rawValue)"
	}

	/// The core forgets the folder between opens, so the app hands it over each time.
	func connectBackupFolder() async {
		refreshFolderState()
		do {
			try await session.setBackupFolder(folderState.url)
		} catch {
			report(error)
		}
		await refreshBackup()
	}

	public func load() async {
		await refreshBackup()
		do {
			snapshots = try await session.snapshots()
			retention = try await session.retention()
		} catch {
			report(error)
		}
	}

	/// This budget's own folder. `nil` goes back to the Mac's default.
	public func chooseBackupFolder(_ folder: URL?) async {
		do {
			try local.rememberBackupFolder(folder, for: budget)
		} catch {
			report(error)
		}
		await folderChanged()
	}

	/// The Mac's default folder, for every budget without a folder of its own.
	public func chooseDefaultBackupFolder(_ folder: URL) async {
		do {
			try local.rememberBackupFolder(folder)
		} catch {
			report(error)
		}
		await folderChanged()
	}

	private func folderChanged() async {
		await connectBackupFolder()
		daily.noteOpenOrSave()
	}

	public func setSchedule(_ schedule: BackupSchedule) {
		self.schedule = schedule
		local.setBackupSchedule(schedule, for: budget)
		refreshFolderState()
		daily.noteOpenOrSave()
	}

	/// The problem the core recorded if the backup failed, or its note, so a manual backup can announce it.
	@discardableResult
	public func backUpNow(today: String = WorkspaceModel.today()) async -> String? {
		guard backup.folder != nil, !isBackingUp else { return nil }
		isBackingUp = true
		defer { isBackingUp = false }
		do {
			try await session.backUpNow(today: today)
		} catch let refused as DocumentError {
			report(refused)
			return nil
		} catch {
			// A failed backup never blocks editing; the core records why in the status.
		}
		guard await refreshBackup() else { return nil }
		return backup.lastProblem ?? backup.lastNote
	}

	/// Backs up on the first open or save of each day (R-REL-4): called when
	/// the budget opens, and again after each save the session reports.
	func startDailyBackups() async {
		await session.observeSaves { [daily] in daily?.noteOpenOrSave() }
		daily.noteOpenOrSave()
	}

	/// A scheduled run for `day`. The folder is looked up again each time, so
	/// a drive that was plugged back in, or a folder changed since, is used at once.
	private func backUpIfDue(on day: String) async -> DailyOutcome {
		refreshFolderState()
		guard schedule != .off, let folder = folderState.url, !isBackingUp else { return .notAttempted }
		isBackingUp = true
		defer { isBackingUp = false }
		if backup.folder != folder {
			try? await session.setBackupFolder(folder)
		}
		let outcome: DailyOutcome
		do {
			switch try await session.backUpIfDue(today: day, weekly: schedule == .weekly) {
			case .notDue, .backedUp: outcome = .settled
			case .wroteNothing: outcome = .failed
			}
		} catch {
			outcome = .failed
		}
		await refreshBackup()
		return outcome
	}

	public func restoreSnapshot(id: String) async {
		guard !isRestoring else { return }
		isRestoring = true
		defer { isRestoring = false }
		do {
			try await session.restoreSnapshot(id: id)
			snapshots = try await session.snapshots()
		} catch {
			report(error)
		}
	}

	public func setRetention(_ retention: Retention) async {
		do {
			try await session.setRetention(retention)
			self.retention = retention
			local.setSnapshotRetention(retention, for: budget)
		} catch {
			report(error)
		}
	}

	@discardableResult
	func refreshBackup() async -> Bool {
		do {
			backup = try await session.backupStatus()
			hasLoadedBackup = true
			onBackupRead?(backup)
			return true
		} catch {
			report(error)
			return false
		}
	}
}

/// Keeps local settings in memory, for tests and previews.
public final class InMemoryBudgetSettings: LocalBudgetSettings, @unchecked Sendable {
	private let lock = NSLock()
	private var folder: URL?
	private var unreachable = false
	private var ownFolders: [URL: URL] = [:]
	private var schedules: [URL: BackupSchedule] = [:]
	private var retentions: [URL: Retention] = [:]
	private var packets: [String: StatementPacket] = [:]
	private var collapsed: [URL: Set<String>] = [:]
	private var pinned: [URL: [Pin]] = [:]
	private var pending: Set<URL> = []
	private var columnWidths: [URL: [String: RegisterColumnWidths]] = [:]
	private var dismissed: [URL: [String: String]] = [:]

	public init() {}

	public func registerColumnWidths(for budget: URL, register: String) -> RegisterColumnWidths {
		lock.withLock { columnWidths[budget]?[register] ?? RegisterColumnWidths() }
	}

	public func setRegisterColumnWidths(_ widths: RegisterColumnWidths, for budget: URL, register: String) {
		lock.withLock { columnWidths[budget, default: [:]][register] = widths.isEmpty ? nil : widths }
	}

	public func dismissedNotices(for budget: URL) -> [String: String] {
		lock.withLock { dismissed[budget] ?? [:] }
	}

	public func setDismissedNotices(_ notices: [String: String], for budget: URL) {
		lock.withLock { dismissed[budget] = notices.isEmpty ? nil : notices }
	}

	public func isSetupPending(for budget: URL) -> Bool {
		lock.withLock { pending.contains(budget) }
	}

	public func setSetupPending(_ isPending: Bool, for budget: URL) {
		lock.withLock {
			if isPending { pending.insert(budget) } else { pending.remove(budget) }
		}
	}

	public func pins(for budget: URL) -> [Pin] {
		lock.withLock { pinned[budget] ?? [] }
	}

	public func setPins(_ pins: [Pin], for budget: URL) {
		lock.withLock { pinned[budget] = pins }
	}

	/// Makes every chosen folder unreachable, as an unplugged drive does:
	/// they stay chosen, but none resolves.
	public func setFoldersReachable(_ reachable: Bool) {
		lock.withLock { unreachable = !reachable }
	}

	public func backupFolder() -> URL? {
		lock.withLock { unreachable ? nil : folder }
	}

	public func rememberBackupFolder(_ folder: URL?) throws {
		lock.withLock { self.folder = folder }
	}

	public func hasChosenBackupFolder() -> Bool {
		lock.withLock { folder != nil }
	}

	public func ownBackupFolder(for budget: URL) -> URL? {
		lock.withLock { unreachable ? nil : ownFolders[budget] }
	}

	public func rememberBackupFolder(_ folder: URL?, for budget: URL) throws {
		lock.withLock { ownFolders[budget] = folder }
	}

	public func hasChosenOwnBackupFolder(for budget: URL) -> Bool {
		lock.withLock { ownFolders[budget] != nil }
	}

	public func backupSchedule(for budget: URL) -> BackupSchedule {
		lock.withLock { schedules[budget] ?? .daily }
	}

	public func setBackupSchedule(_ schedule: BackupSchedule, for budget: URL) {
		lock.withLock { schedules[budget] = schedule }
	}

	public func snapshotRetention(for budget: URL) -> Retention? {
		lock.withLock { retentions[budget] }
	}

	public func setSnapshotRetention(_ retention: Retention, for budget: URL) {
		lock.withLock { retentions[budget] = retention }
	}

	public func statementPacket(for budget: URL, year: Int) -> StatementPacket? {
		lock.withLock { packets["\(budget.path)|\(year)"] }
	}

	public func setStatementPacket(_ packet: StatementPacket?, for budget: URL, year: Int) {
		lock.withLock { packets["\(budget.path)|\(year)"] = packet }
	}

	public func forget(_ budget: URL) {
		lock.withLock {
			collapsed[budget] = nil
			dismissed[budget] = nil
			pinned[budget] = nil
			columnWidths[budget] = nil
			pending.remove(budget)
			ownFolders[budget] = nil
			schedules[budget] = nil
			retentions[budget] = nil
			packets = packets.filter { !$0.key.hasPrefix("\(budget.path)|") }
		}
	}

	public func collapsedGroups(for budget: URL) -> Set<String> {
		lock.withLock { collapsed[budget] ?? [] }
	}

	public func setCollapsedGroups(_ groups: Set<String>, for budget: URL) {
		lock.withLock { collapsed[budget] = groups }
	}
}
