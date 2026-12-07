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

	@ObservationIgnored private let session: any BudgetSession
	@ObservationIgnored private let local: any LocalBudgetSettings
	@ObservationIgnored private let budget: URL
	@ObservationIgnored private let report: (any Error) -> Void

	init(session: any BudgetSession, local: any LocalBudgetSettings, budget: URL, report: @escaping (any Error) -> Void) {
		self.session = session
		self.local = local
		self.budget = budget
		self.report = report
		schedule = local.backupSchedule(for: budget)
	}

	/// The core forgets the folder between opens, so the app hands it over each time.
	func connectBackupFolder() async {
		guard let folder = local.backupFolder(for: budget) else { return }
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
			try local.rememberBackupFolder(folder, for: budget)
			try await session.setBackupFolder(folder.flatMap { _ in local.backupFolder(for: budget) })
		} catch {
			report(error)
		}
		await refreshBackup()
	}

	public func setSchedule(_ schedule: BackupSchedule) {
		self.schedule = schedule
		local.setBackupSchedule(schedule, for: budget)
	}

	/// The problem the core recorded if the backup failed, so a manual backup can announce it.
	@discardableResult
	public func backUpNow() async -> String? {
		guard backup.folder != nil, !isBackingUp else { return nil }
		isBackingUp = true
		defer { isBackingUp = false }
		// A failed backup never blocks editing; the core records why in the status.
		let failed: Bool
		do {
			try await session.backUpNow()
			failed = false
		} catch {
			failed = true
		}
		guard await refreshBackup(), failed else { return nil }
		return backup.lastProblem
	}

	func backUpIfDue(now: Date = .now) async {
		guard backup.folder != nil, schedule.isDue(lastBackup: backup.lastAt, now: now) else { return }
		await backUpNow()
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
	private var folders: [URL: URL] = [:]
	private var schedules: [URL: BackupSchedule] = [:]
	private var packets: [String: StatementPacket] = [:]
	private var collapsed: [URL: Set<String>] = [:]
	private var pinned: [URL: [Pin]] = [:]
	private var pending: Set<URL> = []
	private var paychecks: [URL: PaycheckPlan] = [:]

	public init() {}

	public func isSetupPending(for budget: URL) -> Bool {
		lock.withLock { pending.contains(budget) }
	}

	public func setSetupPending(_ isPending: Bool, for budget: URL) {
		lock.withLock {
			if isPending { pending.insert(budget) } else { pending.remove(budget) }
		}
	}

	public func paycheckPlan(for budget: URL) -> PaycheckPlan? {
		lock.withLock { paychecks[budget] }
	}

	public func setPaycheckPlan(_ plan: PaycheckPlan?, for budget: URL) {
		lock.withLock { paychecks[budget] = plan }
	}

	public func pins(for budget: URL) -> [Pin] {
		lock.withLock { pinned[budget] ?? [] }
	}

	public func setPins(_ pins: [Pin], for budget: URL) {
		lock.withLock { pinned[budget] = pins }
	}

	public func backupFolder(for budget: URL) -> URL? {
		lock.withLock { folders[budget] }
	}

	public func rememberBackupFolder(_ folder: URL?, for budget: URL) throws {
		lock.withLock { folders[budget] = folder }
	}

	public func backupSchedule(for budget: URL) -> BackupSchedule {
		lock.withLock { schedules[budget] ?? .off }
	}

	public func setBackupSchedule(_ schedule: BackupSchedule, for budget: URL) {
		lock.withLock { schedules[budget] = schedule }
	}

	public func statementPacket(for budget: URL, year: Int) -> StatementPacket? {
		lock.withLock { packets["\(budget.path)|\(year)"] }
	}

	public func setStatementPacket(_ packet: StatementPacket?, for budget: URL, year: Int) {
		lock.withLock { packets["\(budget.path)|\(year)"] = packet }
	}

	public func forget(_ budget: URL) {
		lock.withLock {
			folders[budget] = nil
			schedules[budget] = nil
			collapsed[budget] = nil
			pinned[budget] = nil
			pending.remove(budget)
			paychecks[budget] = nil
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
