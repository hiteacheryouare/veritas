import Foundation
import Testing
import VeritasCore
import VeritasKit
@testable import VeritasMacUI

struct BookmarkedBudgetSettingsTests {
	@Test func forgettingABudgetDropsItsSettingsAndLeavesAnotherBudgetsAlone() throws {
		let suite = "veritas-settings-\(UUID().uuidString)"
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }
		let settings = BookmarkedBudgetSettings(defaults: defaults)
		let gone = URL(filePath: "/tmp/budgets/gone", directoryHint: .isDirectory)
		let kept = URL(filePath: "/tmp/budgets/kept", directoryHint: .isDirectory)
		var packet = StatementPacket.standard()
		packet.addPreface()
		for budget in [gone, kept] {
			settings.setCollapsedGroups(["housing"], for: budget)
			settings.setPins([.goal(id: "g")], for: budget)
			settings.setStatementPacket(packet, for: budget, year: 2026)
		}

		settings.forget(gone)

		#expect(settings.collapsedGroups(for: gone).isEmpty)
		#expect(settings.pins(for: gone).isEmpty)
		#expect(settings.statementPacket(for: gone, year: 2026) == nil)
		#expect(settings.collapsedGroups(for: kept) == ["housing"])
		#expect(settings.pins(for: kept) == [.goal(id: "g")])
		#expect(settings.statementPacket(for: kept, year: 2026) == packet)
	}

	@Test func eachBudgetHasItsOwnScheduleThatStartsDailyAndSurvivesRelaunch() throws {
		let suite = "veritas-settings-\(UUID().uuidString)"
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }
		let settings = BookmarkedBudgetSettings(defaults: defaults)
		let home = URL(filePath: "/tmp/budgets/home", directoryHint: .isDirectory)
		let cabin = URL(filePath: "/tmp/budgets/cabin", directoryHint: .isDirectory)
		#expect(settings.backupSchedule(for: home) == .daily)

		settings.setBackupSchedule(.off, for: home)
		settings.setBackupSchedule(.weekly, for: cabin)

		let relaunched = BookmarkedBudgetSettings(defaults: defaults)
		#expect(relaunched.backupSchedule(for: home) == .off)
		#expect(relaunched.backupSchedule(for: cabin) == .weekly)
	}

	@Test func eachBudgetsSnapshotRetentionSurvivesRelaunchUntilItsForgotten() throws {
		let suite = "veritas-settings-\(UUID().uuidString)"
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }
		let settings = BookmarkedBudgetSettings(defaults: defaults)
		let home = URL(filePath: "/tmp/budgets/home", directoryHint: .isDirectory)
		let cabin = URL(filePath: "/tmp/budgets/cabin", directoryHint: .isDirectory)
		#expect(settings.snapshotRetention(for: home) == nil)

		settings.setSnapshotRetention(Retention(hourly: 72, daily: 60, monthly: 24, operationDays: 90), for: home)
		settings.setSnapshotRetention(Retention(hourly: 1, daily: 0, monthly: 0, operationDays: 1), for: cabin)

		let relaunched = BookmarkedBudgetSettings(defaults: defaults)
		#expect(relaunched.snapshotRetention(for: home) == Retention(hourly: 72, daily: 60, monthly: 24, operationDays: 90))
		#expect(relaunched.snapshotRetention(for: cabin) == Retention(hourly: 1, daily: 0, monthly: 0, operationDays: 1))
		relaunched.forget(home)
		#expect(relaunched.snapshotRetention(for: home) == nil)
		#expect(relaunched.snapshotRetention(for: cabin) != nil)
	}

	@Test func forgettingABudgetDropsItsScheduleAndItsOwnFolderButNotTheDefault() throws {
		let suite = "veritas-settings-\(UUID().uuidString)"
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }
		let root = FileManager.default.temporaryDirectory.appending(path: "veritas-folders-\(UUID().uuidString)", directoryHint: .isDirectory)
		let shared = root.appending(path: "shared", directoryHint: .isDirectory)
		let own = root.appending(path: "own", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
		try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: root) }
		let budget = URL(filePath: "/tmp/budgets/home", directoryHint: .isDirectory)
		let settings = BookmarkedBudgetSettings(defaults: defaults)
		try settings.rememberBackupFolder(shared)
		try settings.rememberBackupFolder(own, for: budget)
		settings.setBackupSchedule(.weekly, for: budget)
		#expect(settings.hasChosenOwnBackupFolder(for: budget))

		settings.forget(budget)

		#expect(!settings.hasChosenOwnBackupFolder(for: budget))
		#expect(settings.backupSchedule(for: budget) == .daily)
		#expect(settings.hasChosenBackupFolder())
		#expect(settings.backupFolder()?.standardizedFileURL.path == shared.standardizedFileURL.path)
	}

	@Test func aBudgetsOwnFolderThatMovedIsFollowedToWhereItIsNow() throws {
		// R-REL-4: Cabin's own backup folder is Home's marked folder, which the
		// core renames to Household when that budget is renamed.
		let suite = "veritas-settings-\(UUID().uuidString)"
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }
		let root = FileManager.default.temporaryDirectory.appending(path: "veritas-folders-\(UUID().uuidString)", directoryHint: .isDirectory)
		let home = root.appending(path: "Home", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: root) }
		let cabin = URL(filePath: "/tmp/budgets/cabin", directoryHint: .isDirectory)
		let settings = BookmarkedBudgetSettings(defaults: defaults)
		try settings.rememberBackupFolder(home, for: cabin)
		#expect(settings.ownBackupFolder(for: cabin)?.lastPathComponent == "Home")

		let household = root.appending(path: "Household", directoryHint: .isDirectory)
		try FileManager.default.moveItem(at: home, to: household)

		#expect(settings.ownBackupFolder(for: cabin)?.lastPathComponent == "Household", "the open window follows it")
		#expect(BookmarkedBudgetSettings(defaults: defaults).ownBackupFolder(for: cabin)?.lastPathComponent == "Household", "and so does the next launch")
	}

	@Test func aFolderThatIsGoneIsLookedForAgainOnlyAfterAWhile() throws {
		let suite = "veritas-settings-\(UUID().uuidString)"
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }
		let root = FileManager.default.temporaryDirectory.appending(path: "veritas-folders-\(UUID().uuidString)", directoryHint: .isDirectory)
		let shared = root.appending(path: "Backups", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: root) }
		let clock = TestClock()
		let settings = BookmarkedBudgetSettings(defaults: defaults, now: clock.now)
		try settings.rememberBackupFolder(shared)
		#expect(settings.backupFolder() != nil)

		try FileManager.default.removeItem(at: shared)
		#expect(settings.backupFolder() == nil)
		try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)

		clock.advance(by: 10)
		#expect(settings.backupFolder() == nil, "not looked for again so soon")
		clock.advance(by: 30)
		#expect(settings.backupFolder()?.lastPathComponent == "Backups")
	}

	@Test func choosingAFolderAgainIsNeverHeldBackByOneThatWasGone() throws {
		let suite = "veritas-settings-\(UUID().uuidString)"
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }
		let root = FileManager.default.temporaryDirectory.appending(path: "veritas-folders-\(UUID().uuidString)", directoryHint: .isDirectory)
		let first = root.appending(path: "First", directoryHint: .isDirectory)
		let second = root.appending(path: "Second", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: first, withIntermediateDirectories: true)
		try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: root) }
		let settings = BookmarkedBudgetSettings(defaults: defaults, now: TestClock().now)
		try settings.rememberBackupFolder(first)
		try FileManager.default.removeItem(at: first)
		#expect(settings.backupFolder() == nil)

		try settings.rememberBackupFolder(second)

		#expect(settings.backupFolder()?.lastPathComponent == "Second")
	}

	@Test func registerWidthsAreKeptPerBudgetAndRegisterAcrossARelaunch() throws {
		let suite = "veritas-settings-\(UUID().uuidString)"
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }
		let settings = BookmarkedBudgetSettings(defaults: defaults)
		let home = URL(filePath: "/tmp/budgets/home", directoryHint: .isDirectory)
		let cabin = URL(filePath: "/tmp/budgets/cabin", directoryHint: .isDirectory)
		let checking = RegisterColumnWidths(fixed: ["amount": 140], shares: ["payee": 300, "notes": 200])
		settings.setRegisterColumnWidths(checking, for: home, register: "account:checking")
		settings.setRegisterColumnWidths(RegisterColumnWidths(fixed: ["date": 120]), for: home, register: "onBudget")
		settings.setRegisterColumnWidths(RegisterColumnWidths(fixed: ["amount": 90]), for: cabin, register: "account:checking")

		let relaunched = BookmarkedBudgetSettings(defaults: defaults)
		#expect(relaunched.registerColumnWidths(for: home, register: "account:checking") == checking)
		#expect(relaunched.registerColumnWidths(for: home, register: "onBudget").fixed == ["date": 120])
		#expect(relaunched.registerColumnWidths(for: home, register: "all").isEmpty)
		#expect(relaunched.registerColumnWidths(for: cabin, register: "account:checking").fixed == ["amount": 90])

		relaunched.forget(home)
		#expect(relaunched.registerColumnWidths(for: home, register: "account:checking").isEmpty)
		#expect(relaunched.registerColumnWidths(for: cabin, register: "account:checking").fixed == ["amount": 90])
	}

	@Test func noFolderIsKnownUntilOneIsChosen() throws {
		let suite = "veritas-settings-\(UUID().uuidString)"
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }
		let settings = BookmarkedBudgetSettings(defaults: defaults)

		#expect(settings.backupFolder() == nil)
		#expect(!settings.hasChosenBackupFolder())
		#expect(settings.ownBackupFolder(for: URL(filePath: "/tmp/budgets/any", directoryHint: .isDirectory)) == nil)
	}
}

private final class TestClock: @unchecked Sendable {
	private let lock = NSLock()
	private var time = Date(timeIntervalSince1970: 1_800_000_000)

	var now: @Sendable () -> Date { { [self] in lock.withLock { time } } }

	func advance(by seconds: TimeInterval) {
		lock.withLock { time += seconds }
	}
}
