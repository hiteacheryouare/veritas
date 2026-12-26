import Foundation
import VeritasCore
import VeritasKit

/// Keeps the Mac's default backup folder, and any folder a budget has of its
/// own, as security-scoped bookmarks, so the sandboxed app can write to them
/// again after a relaunch (R-REL-4).
final class BookmarkedBudgetSettings: LocalBudgetSettings, @unchecked Sendable {
	private let defaults: UserDefaults
	private let lock = NSLock()
	private var accessing: [String: URL] = [:]
	private var failedAt: [String: Date] = [:]
	private let now: @Sendable () -> Date

	private static let defaultFolderKey = "backupFolderBookmark"
	private static let ownFoldersKey = "backupFolderBookmarks"
	private static let schedulesKey = "backupSchedules"
	private static let retentionsKey = "snapshotRetentions"
	private static let columnWidthsKey = "registerColumnWidths"
	private static let defaultSlot = ""
	private static let retryAfter: TimeInterval = 30

	init(defaults: UserDefaults = .standard, now: @escaping @Sendable () -> Date = Date.init) {
		self.defaults = defaults
		self.now = now
	}

	func hasChosenBackupFolder() -> Bool {
		defaults.data(forKey: Self.defaultFolderKey) != nil
	}

	func backupFolder() -> URL? {
		resolve(slot: Self.defaultSlot, bookmark: defaults.data(forKey: Self.defaultFolderKey)) { [defaults] fresh in
			defaults.set(fresh, forKey: Self.defaultFolderKey)
		}
	}

	func rememberBackupFolder(_ folder: URL?) throws {
		let bookmark = try folder?.bookmarkData(options: .withSecurityScope)
		lock.withLock {
			stopAccessing(Self.defaultSlot)
			defaults.set(bookmark, forKey: Self.defaultFolderKey)
		}
	}

	func hasChosenOwnBackupFolder(for budget: URL) -> Bool {
		ownBookmarks[key(budget)] != nil
	}

	func ownBackupFolder(for budget: URL) -> URL? {
		let name = key(budget)
		return resolve(slot: name, bookmark: ownBookmarks[name]) { [self] fresh in
			var all = ownBookmarks
			all[name] = fresh
			ownBookmarks = all
		}
	}

	func rememberBackupFolder(_ folder: URL?, for budget: URL) throws {
		let bookmark = try folder?.bookmarkData(options: .withSecurityScope)
		lock.withLock {
			stopAccessing(key(budget))
			var all = ownBookmarks
			all[key(budget)] = bookmark
			ownBookmarks = all
		}
	}

	func backupSchedule(for budget: URL) -> BackupSchedule {
		let raw = (defaults.dictionary(forKey: Self.schedulesKey) as? [String: String])?[key(budget)]
		return raw.flatMap(BackupSchedule.init(rawValue:)) ?? .daily
	}

	func setBackupSchedule(_ schedule: BackupSchedule, for budget: URL) {
		var all = defaults.dictionary(forKey: Self.schedulesKey) as? [String: String] ?? [:]
		all[key(budget)] = schedule.rawValue
		defaults.set(all, forKey: Self.schedulesKey)
	}

	/// Kept as hourly, daily, monthly and days before changes, in that order.
	func snapshotRetention(for budget: URL) -> Retention? {
		let kept = (defaults.dictionary(forKey: Self.retentionsKey) as? [String: [Int]])?[key(budget)] ?? []
		let counts = kept.compactMap(UInt32.init(exactly:))
		guard kept.count == 4, counts.count == 4 else { return nil }
		return Retention(hourly: counts[0], daily: counts[1], monthly: counts[2], operationDays: counts[3])
	}

	func setSnapshotRetention(_ retention: Retention, for budget: URL) {
		var all = defaults.dictionary(forKey: Self.retentionsKey) as? [String: [Int]] ?? [:]
		all[key(budget)] = [retention.hourly, retention.daily, retention.monthly, retention.operationDays].map(Int.init)
		defaults.set(all, forKey: Self.retentionsKey)
	}

	/// Resolves a bookmark and holds its sandbox access until it's replaced.
	/// A folder that moved since, as a budget's own folder inside another
	/// budget's marked folder does when that budget is renamed, is resolved
	/// again, so the bookmark follows it. A bookmark that just failed to
	/// resolve, say to an unplugged drive, isn't tried again for a while, and
	/// never mounts a volume.
	private func resolve(slot: String, bookmark: Data?, refresh: (Data) -> Void) -> URL? {
		lock.withLock {
			if let folder = accessing[slot] {
				if FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) { return folder }
				stopAccessing(slot)
			}
			guard let bookmark else { return nil }
			if let failed = failedAt[slot], now().timeIntervalSince(failed) < Self.retryAfter { return nil }
			var isStale = false
			guard let folder = try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutMounting], bookmarkDataIsStale: &isStale),
				folder.startAccessingSecurityScopedResource()
			else {
				failedAt[slot] = now()
				return nil
			}
			failedAt[slot] = nil
			if isStale, let fresh = try? folder.bookmarkData(options: .withSecurityScope) {
				refresh(fresh)
			}
			accessing[slot] = folder
			return folder
		}
	}

	private func stopAccessing(_ slot: String) {
		failedAt[slot] = nil
		accessing.removeValue(forKey: slot)?.stopAccessingSecurityScopedResource()
	}

	private var ownBookmarks: [String: Data] {
		get { defaults.dictionary(forKey: Self.ownFoldersKey) as? [String: Data] ?? [:] }
		set { defaults.set(newValue, forKey: Self.ownFoldersKey) }
	}

	func statementPacket(for budget: URL, year: Int) -> StatementPacket? {
		lock.withLock {
			(defaults.dictionary(forKey: "statementPackets") as? [String: Data])?[packetKey(budget, year)]
				.flatMap { try? JSONDecoder().decode(StatementPacket.self, from: $0) }
		}
	}

	func setStatementPacket(_ packet: StatementPacket?, for budget: URL, year: Int) {
		lock.withLock {
			var all = defaults.dictionary(forKey: "statementPackets") as? [String: Data] ?? [:]
			all[packetKey(budget, year)] = packet.flatMap { try? JSONEncoder().encode($0) }
			defaults.set(all, forKey: "statementPackets")
		}
	}

	func isSetupPending(for budget: URL) -> Bool {
		(defaults.stringArray(forKey: "setupPendingBudgets") ?? []).contains(key(budget))
	}

	func setSetupPending(_ pending: Bool, for budget: URL) {
		var all = Set(defaults.stringArray(forKey: "setupPendingBudgets") ?? [])
		if pending { all.insert(key(budget)) } else { all.remove(key(budget)) }
		defaults.set(all.sorted(), forKey: "setupPendingBudgets")
	}

	func forget(_ budget: URL) {
		lock.withLock {
			stopAccessing(key(budget))
			for name in ["collapsedBudgetGroups", "dismissedNotices", "sidebarPins", Self.columnWidthsKey, Self.ownFoldersKey, Self.schedulesKey, Self.retentionsKey] {
				guard var all = defaults.dictionary(forKey: name) else { continue }
				all[key(budget)] = nil
				defaults.set(all, forKey: name)
			}
			setSetupPending(false, for: budget)
			let packets = defaults.dictionary(forKey: "statementPackets") ?? [:]
			defaults.set(packets.filter { !$0.key.hasPrefix("\(key(budget))|") }, forKey: "statementPackets")
		}
	}

	private func packetKey(_ budget: URL, _ year: Int) -> String {
		"\(key(budget))|\(year)"
	}

	func dismissedNotices(for budget: URL) -> [String: String] {
		(defaults.dictionary(forKey: "dismissedNotices") as? [String: [String: String]])?[key(budget)] ?? [:]
	}

	func setDismissedNotices(_ notices: [String: String], for budget: URL) {
		var all = defaults.dictionary(forKey: "dismissedNotices") as? [String: [String: String]] ?? [:]
		all[key(budget)] = notices.isEmpty ? nil : notices
		defaults.set(all, forKey: "dismissedNotices")
	}

	func collapsedGroups(for budget: URL) -> Set<String> {
		let all = defaults.dictionary(forKey: "collapsedBudgetGroups") as? [String: [String]]
		return Set(all?[key(budget)] ?? [])
	}

	func setCollapsedGroups(_ groups: Set<String>, for budget: URL) {
		var all = defaults.dictionary(forKey: "collapsedBudgetGroups") as? [String: [String]] ?? [:]
		all[key(budget)] = groups.isEmpty ? nil : groups.sorted()
		defaults.set(all, forKey: "collapsedBudgetGroups")
	}

	func pins(for budget: URL) -> [Pin] {
		let stored = (defaults.dictionary(forKey: "sidebarPins") as? [String: Data])?[key(budget)]
		return stored.flatMap { try? JSONDecoder().decode([Pin].self, from: $0) } ?? []
	}

	func setPins(_ pins: [Pin], for budget: URL) {
		var all = defaults.dictionary(forKey: "sidebarPins") as? [String: Data] ?? [:]
		all[key(budget)] = pins.isEmpty ? nil : try? JSONEncoder().encode(pins)
		defaults.set(all, forKey: "sidebarPins")
	}

	func registerColumnWidths(for budget: URL, register: String) -> RegisterColumnWidths {
		let stored = (defaults.dictionary(forKey: Self.columnWidthsKey) as? [String: Data])?[key(budget)]
		let all = stored.flatMap { try? JSONDecoder().decode([String: RegisterColumnWidths].self, from: $0) }
		return all?[register] ?? RegisterColumnWidths()
	}

	func setRegisterColumnWidths(_ widths: RegisterColumnWidths, for budget: URL, register: String) {
		lock.withLock {
			var all = defaults.dictionary(forKey: Self.columnWidthsKey) as? [String: Data] ?? [:]
			var registers = all[key(budget)].flatMap { try? JSONDecoder().decode([String: RegisterColumnWidths].self, from: $0) } ?? [:]
			registers[register] = widths.isEmpty ? nil : widths
			all[key(budget)] = registers.isEmpty ? nil : try? JSONEncoder().encode(registers)
			defaults.set(all, forKey: Self.columnWidthsKey)
		}
	}

	private func key(_ budget: URL) -> String {
		budget.standardizedFileURL.path(percentEncoded: false)
	}
}
