import Foundation
import VeritasKit

/// Keeps each budget's backup folder as a security-scoped bookmark, so the
/// sandboxed app can write to it again after a relaunch (R-REL-4).
final class BookmarkedBudgetSettings: LocalBudgetSettings, @unchecked Sendable {
	private let defaults: UserDefaults
	private let lock = NSLock()
	private var accessing: [URL: URL] = [:]

	init(defaults: UserDefaults = .standard) {
		self.defaults = defaults
	}

	func backupFolder(for budget: URL) -> URL? {
		lock.withLock {
			if let folder = accessing[budget] { return folder }
			guard let bookmark = bookmarks[key(budget)] else { return nil }
			var isStale = false
			guard let folder = try? URL(resolvingBookmarkData: bookmark, options: .withSecurityScope, bookmarkDataIsStale: &isStale),
				folder.startAccessingSecurityScopedResource()
			else { return nil }
			if isStale, let fresh = try? folder.bookmarkData(options: .withSecurityScope) {
				var all = bookmarks
				all[key(budget)] = fresh
				bookmarks = all
			}
			accessing[budget] = folder
			return folder
		}
	}

	func rememberBackupFolder(_ folder: URL?, for budget: URL) throws {
		let bookmark = try folder?.bookmarkData(options: .withSecurityScope)
		lock.withLock {
			accessing.removeValue(forKey: budget)?.stopAccessingSecurityScopedResource()
			var all = bookmarks
			all[key(budget)] = bookmark
			bookmarks = all
		}
	}

	func backupSchedule(for budget: URL) -> BackupSchedule {
		let raw = (defaults.dictionary(forKey: "backupSchedules") as? [String: String])?[key(budget)]
		return raw.flatMap(BackupSchedule.init(rawValue:)) ?? .off
	}

	func setBackupSchedule(_ schedule: BackupSchedule, for budget: URL) {
		var all = defaults.dictionary(forKey: "backupSchedules") as? [String: String] ?? [:]
		all[key(budget)] = schedule.rawValue
		defaults.set(all, forKey: "backupSchedules")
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

	func paycheckPlan(for budget: URL) -> PaycheckPlan? {
		(defaults.dictionary(forKey: "paycheckPlans") as? [String: Data])?[key(budget)]
			.flatMap { try? JSONDecoder().decode(PaycheckPlan.self, from: $0) }
	}

	func setPaycheckPlan(_ plan: PaycheckPlan?, for budget: URL) {
		var all = defaults.dictionary(forKey: "paycheckPlans") as? [String: Data] ?? [:]
		all[key(budget)] = plan.flatMap { try? JSONEncoder().encode($0) }
		defaults.set(all, forKey: "paycheckPlans")
	}

	func forget(_ budget: URL) {
		lock.withLock {
			accessing.removeValue(forKey: budget)?.stopAccessingSecurityScopedResource()
			for name in ["backupFolderBookmarks", "backupSchedules", "collapsedBudgetGroups", "sidebarPins", "paycheckPlans"] {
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

	private var bookmarks: [String: Data] {
		get { defaults.dictionary(forKey: "backupFolderBookmarks") as? [String: Data] ?? [:] }
		set { defaults.set(newValue, forKey: "backupFolderBookmarks") }
	}

	private func key(_ budget: URL) -> String {
		budget.standardizedFileURL.path(percentEncoded: false)
	}
}
