import Foundation
import Observation
import VeritasCore

/// Settings for the open budget: backups (R-REL-4) and snapshots (R-REL-3).
@MainActor
@Observable
public final class BudgetSettingsModel {
	public private(set) var backup = BackupStatus.none
	public private(set) var schedule = BackupSchedule.off
	public private(set) var snapshots: [SnapshotInfo] = []
	public private(set) var retention: Retention?
	public private(set) var isBackingUp = false
	public private(set) var isRestoring = false
	/// The backup status has been read at least once, so "no folder" is
	/// known and not just not loaded yet.
	public private(set) var hasLoadedBackup = false

	@ObservationIgnored private let session: any BudgetSession
	@ObservationIgnored private let local: any LocalBudgetSettings
	@ObservationIgnored private let report: (any Error) -> Void
	@ObservationIgnored private(set) var daily: DailyBackup!

	init(
		session: any BudgetSession,
		local: any LocalBudgetSettings,
		today: @escaping @Sendable () -> String = { WorkspaceModel.today() },
		report: @escaping (any Error) -> Void
	) {
		self.session = session
		self.local = local
		self.report = report
		schedule = local.backupSchedule()
		daily = DailyBackup(today: today) { [weak self] day in
			await self?.backUpIfDue(on: day) ?? false
		}
	}

	/// Backups are on and there's nowhere to put them yet, as when the
	/// onboarding step was skipped.
	public var needsBackupFolder: Bool {
		hasLoadedBackup && backup.folder == nil && schedule == .daily
	}

	/// The core forgets the folder between opens, so the app hands it over each time.
	func connectBackupFolder() async {
		guard let folder = local.backupFolder() else {
			await refreshBackup()
			return
		}
		do {
			try await session.setBackupFolder(folder)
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

	public func chooseBackupFolder(_ folder: URL?) async {
		do {
			try local.rememberBackupFolder(folder)
			try await session.setBackupFolder(folder.flatMap { _ in local.backupFolder() })
		} catch {
			report(error)
		}
		await refreshBackup()
		daily.noteOpenOrSave()
	}

	public func setSchedule(_ schedule: BackupSchedule) {
		self.schedule = schedule
		local.setBackupSchedule(schedule)
		daily.noteOpenOrSave()
	}

	/// The problem the core recorded if the backup failed, so a manual backup can announce it.
	@discardableResult
	public func backUpNow(today: String = WorkspaceModel.today()) async -> String? {
		guard backup.folder != nil, !isBackingUp else { return nil }
		isBackingUp = true
		defer { isBackingUp = false }
		// A failed backup never blocks editing; the core records why in the status.
		try? await session.backUpNow(today: today)
		guard await refreshBackup() else { return nil }
		return backup.lastProblem
	}

	/// Backs up on the first open or save of each day (R-REL-4): called when
	/// the budget opens, and again after each save the session reports.
	func startDailyBackups() async {
		await session.observeSaves { [daily] in daily?.noteOpenOrSave() }
		daily.noteOpenOrSave()
	}

	/// True once `day` needs nothing more: the backup ran, or was already
	/// there. False leaves the day open for the next open or save.
	private func backUpIfDue(on day: String) async -> Bool {
		guard backup.folder != nil, schedule == .daily, !isBackingUp else { return false }
		isBackingUp = true
		defer { isBackingUp = false }
		let settled: Bool
		do {
			_ = try await session.backUpIfDue(today: day)
			settled = true
		} catch {
			settled = false
		}
		await refreshBackup()
		return settled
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
		} catch {
			report(error)
		}
	}

	@discardableResult
	func refreshBackup() async -> Bool {
		do {
			backup = try await session.backupStatus()
			hasLoadedBackup = true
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
	private var schedule = BackupSchedule.daily
	private var packets: [String: StatementPacket] = [:]
	private var collapsed: [URL: Set<String>] = [:]
	private var pinned: [URL: [Pin]] = [:]
	private var pending: Set<URL> = []

	public init() {}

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

	public func backupFolder() -> URL? {
		lock.withLock { folder }
	}

	public func rememberBackupFolder(_ folder: URL?) throws {
		lock.withLock { self.folder = folder }
	}

	public func backupSchedule() -> BackupSchedule {
		lock.withLock { schedule }
	}

	public func setBackupSchedule(_ schedule: BackupSchedule) {
		lock.withLock { self.schedule = schedule }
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
			pinned[budget] = nil
			pending.remove(budget)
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
