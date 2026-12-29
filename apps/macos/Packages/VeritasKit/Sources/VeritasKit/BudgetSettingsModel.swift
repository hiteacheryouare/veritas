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
	/// The day, or the ISO week when backups are weekly, whose scheduled backup found no folder to write to.
	public private(set) var missedBackup: String?
	/// Runs each time the last backup's outcome is read.
	@ObservationIgnored var onBackupRead: ((BackupStatus) -> Void)?

	@ObservationIgnored private let session: any BudgetSession
	@ObservationIgnored private let local: any LocalBudgetSettings
	@ObservationIgnored private let place: Locked<URL>
	private var budget: URL { place.value }
	@ObservationIgnored private let report: (any Error) -> Void
	@ObservationIgnored private(set) var daily: DailyBackup!
	@ObservationIgnored private let today: @Sendable () -> String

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
		let place = Locked(budget)
		self.place = place
		self.report = report
		self.today = today
		schedule = local.backupSchedule(for: budget)
		daily = DailyBackup(today: today, now: now, scope: { [local] in Self.scope(local, place.value) }) { [weak self] day in
			await self?.backUpIfDue(on: day) ?? .notAttempted
		}
		refreshFolderState()
	}

	/// The budget's file moved, and its settings with it.
	func moved(to budget: URL) {
		place.set(budget)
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
		if schedule != .off, folderState == .none { missedBackup = period(of: day) }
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

	/// A scheduled backup is due once a day, or once an ISO week (Monday to Sunday) when weekly.
	private func period(of day: String) -> String {
		guard schedule == .weekly, let date = try? Date(day, strategy: .iso8601.year().month().day()) else { return day }
		var calendar = Calendar(identifier: .iso8601)
		calendar.timeZone = .gmt
		let week = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
		return "\(week.yearForWeekOfYear ?? 0)-W\(week.weekOfYear ?? 0)"
	}

	/// The notice asking for a backup folder. It asks once, and after a close it comes back only
	/// when a scheduled backup came due with no folder, once for each day or week that happens.
	public func folderReminder(_ dismissals: NoticeDismissals) -> BackupFolderReminder? {
		guard needsBackupFolder else { return nil }
		let current = period(of: today())
		let missedNews = { (period: String) in "\(BackupWords.folderMissed)|\(period)" }
		let ask = "\(BackupWords.folderBanner)|"
		if !dismissals.hides(BackupFolderReminder.askID, saying: ask) {
			return BackupFolderReminder(id: BackupFolderReminder.askID, message: BackupWords.folderBanner) {
				dismissals.dismiss(BackupFolderReminder.askID, saying: ask, lasts: .untilItChanges)
				dismissals.dismiss(BackupFolderReminder.missedID, saying: missedNews(current), lasts: .untilItChanges)
			}
		}
		guard missedBackup == current, !dismissals.hides(BackupFolderReminder.missedID, saying: missedNews(current)) else { return nil }
		return BackupFolderReminder(id: BackupFolderReminder.missedID, message: BackupWords.folderMissed) {
			dismissals.dismiss(BackupFolderReminder.missedID, saying: missedNews(current), lasts: .untilItChanges)
		}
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
	private var ownFolders: [String: URL] = [:]
	private var schedules: [String: BackupSchedule] = [:]
	private var retentions: [String: Retention] = [:]
	private var packets: [String: [Int: StatementPacket]] = [:]
	private var collapsed: [String: Set<String>] = [:]
	private var pinned: [String: [Pin]] = [:]
	private var pending: Set<String> = []
	private var columnWidths: [String: [String: RegisterColumnWidths]] = [:]
	private var dismissed: [String: [String: String]] = [:]
	private var movedIn: [String: MovedIntoFile] = [:]
	/// Lets a test look at what's still there when a budget is forgotten.
	var onForget: (@Sendable (URL) -> Void)?

	public init() {}

	private func key(_ budget: URL) -> String { RecentBudgets.key(budget) }

	public func registerColumnWidths(for budget: URL, register: String) -> RegisterColumnWidths {
		lock.withLock { columnWidths[key(budget)]?[register] ?? RegisterColumnWidths() }
	}

	public func setRegisterColumnWidths(_ widths: RegisterColumnWidths, for budget: URL, register: String) {
		lock.withLock { columnWidths[key(budget), default: [:]][register] = widths.isEmpty ? nil : widths }
	}

	public func dismissedNotices(for budget: URL) -> [String: String] {
		lock.withLock { dismissed[key(budget)] ?? [:] }
	}

	public func setDismissedNotices(_ notices: [String: String], for budget: URL) {
		lock.withLock { dismissed[key(budget)] = notices.isEmpty ? nil : notices }
	}

	public func movedIntoFile(for budget: URL) -> MovedIntoFile? {
		lock.withLock { movedIn[key(budget)] }
	}

	public func setMovedIntoFile(_ moved: MovedIntoFile?, for budget: URL) {
		lock.withLock { movedIn[key(budget)] = moved?.isEmpty == true ? nil : moved }
	}

	public func isSetupPending(for budget: URL) -> Bool {
		lock.withLock { pending.contains(key(budget)) }
	}

	public func setSetupPending(_ isPending: Bool, for budget: URL) {
		lock.withLock {
			if isPending { pending.insert(key(budget)) } else { pending.remove(key(budget)) }
		}
	}

	public func pins(for budget: URL) -> [Pin] {
		lock.withLock { pinned[key(budget)] ?? [] }
	}

	public func setPins(_ pins: [Pin], for budget: URL) {
		lock.withLock { pinned[key(budget)] = pins }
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
		lock.withLock { unreachable ? nil : ownFolders[key(budget)] }
	}

	public func rememberBackupFolder(_ folder: URL?, for budget: URL) throws {
		lock.withLock { ownFolders[key(budget)] = folder }
	}

	public func hasChosenOwnBackupFolder(for budget: URL) -> Bool {
		lock.withLock { ownFolders[key(budget)] != nil }
	}

	public func backupSchedule(for budget: URL) -> BackupSchedule {
		lock.withLock { schedules[key(budget)] ?? .daily }
	}

	public func setBackupSchedule(_ schedule: BackupSchedule, for budget: URL) {
		lock.withLock { schedules[key(budget)] = schedule }
	}

	public func snapshotRetention(for budget: URL) -> Retention? {
		lock.withLock { retentions[key(budget)] }
	}

	public func setSnapshotRetention(_ retention: Retention, for budget: URL) {
		lock.withLock { retentions[key(budget)] = retention }
	}

	public func statementPackets(for budget: URL) -> [Int: StatementPacket] {
		lock.withLock { packets[key(budget)] ?? [:] }
	}

	public func setStatementPacket(_ packet: StatementPacket?, for budget: URL, year: Int) {
		lock.withLock { packets[key(budget), default: [:]][year] = packet }
	}

	public func hasStatementPackets(for budget: URL) -> Bool {
		lock.withLock { packets[key(budget)]?.isEmpty == false }
	}

	public func moved(_ moves: [BudgetMove]) {
		lock.withLock {
			let filled = Set(ownFolders.keys).union(schedules.keys).union(retentions.keys).union(packets.keys)
				.union(collapsed.keys).union(pinned.keys).union(columnWidths.keys).union(pending).union(dismissed.keys).union(movedIn.keys)
			let names = moves.filter(\.changesPath).map { (key($0.from), key($0.to)) }.filter { filled.contains($0.0) }
			ownFolders = ownFolders.rekeyed(names)
			schedules = schedules.rekeyed(names)
			retentions = retentions.rekeyed(names)
			packets = packets.rekeyed(names)
			collapsed = collapsed.rekeyed(names)
			pinned = pinned.rekeyed(names)
			columnWidths = columnWidths.rekeyed(names)
			dismissed = dismissed.rekeyed(names)
			movedIn = movedIn.rekeyed(names)
			pending = Set(Dictionary(uniqueKeysWithValues: pending.map { ($0, true) }).rekeyed(names).keys)
		}
	}

	public func copied(from original: URL, to copy: URL) {
		lock.withLock {
			packets[key(copy)] = packets[key(original)]
			pinned[key(copy)] = pinned[key(original)]
			collapsed[key(copy)] = collapsed[key(original)]
			columnWidths[key(copy)] = columnWidths[key(original)]
		}
	}

	public func forget(_ budget: URL) {
		onForget?(budget)
		lock.withLock {
			collapsed[key(budget)] = nil
			pinned[key(budget)] = nil
			columnWidths[key(budget)] = nil
			pending.remove(key(budget))
			ownFolders[key(budget)] = nil
			schedules[key(budget)] = nil
			retentions[key(budget)] = nil
			packets[key(budget)] = nil
			dismissed[key(budget)] = nil
			movedIn[key(budget)] = nil
		}
	}

	public func collapsedGroups(for budget: URL) -> Set<String> {
		lock.withLock { collapsed[key(budget)] ?? [] }
	}

	public func setCollapsedGroups(_ groups: Set<String>, for budget: URL) {
		lock.withLock { collapsed[key(budget)] = groups }
	}
}

public extension Dictionary {
	/// Every entry under a pair's first key moved to its second, all at once.
	/// What was under a second key is dropped, unless it moves too.
	func rekeyed(_ names: [(Key, Key)]) -> [Key: Value] {
		let changed = Set(names.flatMap { [$0.0, $0.1] })
		var result = filter { !changed.contains($0.key) }
		for (old, new) in names {
			if let value = self[old] { result[new] = value }
		}
		return result
	}
}

/// What the window shows while backups are on and have no folder.
public struct BackupFolderReminder {
	public static let askID = "backupFolderBanner"
	public static let missedID = "backupFolderMissedBanner"

	public let id: String
	public let message: String
	public let close: () -> Void
}
