import Foundation
import Testing
import VeritasCore
import VeritasKit
import VeritasTestSupport
@testable import VeritasMacUI

struct BookmarkedBudgetSettingsTests {
	@Test func forgettingABudgetDropsItsSettingsAndLeavesAnotherBudgetsAlone() throws {
		let suite = TestDefaults.suite("veritas-settings")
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
			settings.setMovedIntoFile(MovedIntoFile(years: [2025], pins: [.goal(id: "g")], generations: ["1"]), for: budget)
		}

		settings.forget(gone)
		#expect(settings.movedIntoFile(for: gone) == nil)
		#expect(settings.movedIntoFile(for: kept) == MovedIntoFile(years: [2025], pins: [.goal(id: "g")], generations: ["1"]))

		#expect(settings.collapsedGroups(for: gone).isEmpty)
		#expect(settings.pins(for: gone).isEmpty)
		#expect(settings.statementPackets(for: gone)[2026] == nil)
		#expect(settings.collapsedGroups(for: kept) == ["housing"])
		#expect(settings.pins(for: kept) == [.goal(id: "g")])
		#expect(settings.statementPackets(for: kept)[2026] == packet)
	}

	@Test func eachBudgetHasItsOwnScheduleThatStartsDailyAndSurvivesRelaunch() throws {
		let suite = TestDefaults.suite("veritas-settings")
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
		let suite = TestDefaults.suite("veritas-settings")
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
		let suite = TestDefaults.suite("veritas-settings")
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
		let suite = TestDefaults.suite("veritas-settings")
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
		let suite = TestDefaults.suite("veritas-settings")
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
		let suite = TestDefaults.suite("veritas-settings")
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
		let suite = TestDefaults.suite("veritas-settings")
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

	/// Sets everything this Mac keeps for one budget.
	private func fill(_ settings: BookmarkedBudgetSettings, for budget: URL, folder: URL, preface: String) throws {
		try settings.rememberBackupFolder(folder, for: budget)
		settings.setBackupSchedule(.weekly, for: budget)
		settings.setSnapshotRetention(Retention(hourly: 6, daily: 5, monthly: 4, operationDays: 3), for: budget)
		settings.setPins([.goal(id: preface)], for: budget)
		settings.setCollapsedGroups([preface], for: budget)
		settings.setSetupPending(true, for: budget)
		settings.setDismissedNotices(["banner": preface], for: budget)
		settings.setRegisterColumnWidths(RegisterColumnWidths(fixed: ["amount": 140]), for: budget, register: "all")
		for year in [2025, 2026] {
			settings.setStatementPacket(StatementPacket(pages: [PacketPage(content: .preface(text: "\(preface) \(year)"))]), for: budget, year: year)
		}
	}

	private func expectFilled(_ settings: BookmarkedBudgetSettings, for budget: URL, folder: URL, preface: String) {
		#expect(settings.ownBackupFolder(for: budget)?.standardizedFileURL.path == folder.standardizedFileURL.path)
		#expect(settings.backupSchedule(for: budget) == .weekly)
		#expect(settings.snapshotRetention(for: budget)?.operationDays == 3)
		#expect(settings.pins(for: budget) == [.goal(id: preface)])
		#expect(settings.collapsedGroups(for: budget) == [preface])
		#expect(settings.isSetupPending(for: budget))
		#expect(settings.dismissedNotices(for: budget) == ["banner": preface])
		#expect(settings.registerColumnWidths(for: budget, register: "all").fixed == ["amount": 140])
		for year in [2025, 2026] {
			#expect(settings.statementPackets(for: budget)[year]?.pages.map(\.content) == [.preface(text: "\(preface) \(year)")])
		}
	}

	private func scratch() throws -> (defaults: UserDefaults, suite: String, root: URL, folders: [URL]) {
		let suite = TestDefaults.suite("veritas-settings")
		let root = FileManager.default.temporaryDirectory.appending(path: "veritas-folders-\(UUID().uuidString)", directoryHint: .isDirectory)
		let folders = ["One", "Two"].map { root.appending(path: $0, directoryHint: .isDirectory) }
		for folder in folders { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
		return (try #require(UserDefaults(suiteName: suite)), suite, root, folders)
	}

	@Test func everySettingFollowsAMovedBudgetAndNoneIsLeftUnderItsOldPath() throws {
		let (defaults, suite, root, folders) = try scratch()
		defer {
			defaults.removePersistentDomain(forName: suite)
			try? FileManager.default.removeItem(at: root)
		}
		let home = URL(filePath: "/tmp/budgets/Home|2026.veritas")
		let household = URL(filePath: "/tmp/budgets/Household.veritas")
		let cabin = URL(filePath: "/tmp/budgets/Cabin.veritas")
		let settings = BookmarkedBudgetSettings(defaults: defaults)
		try fill(settings, for: home, folder: folders[0], preface: "home")
		try fill(settings, for: cabin, folder: folders[1], preface: "cabin")

		#expect(settings.hasStatementPackets(for: home) && !settings.hasStatementPackets(for: household))
		settings.moved(from: home, to: household)
		#expect(settings.hasStatementPackets(for: household) && !settings.hasStatementPackets(for: home))

		expectFilled(settings, for: household, folder: folders[0], preface: "home")
		expectFilled(settings, for: cabin, folder: folders[1], preface: "cabin")
		expectFilled(BookmarkedBudgetSettings(defaults: defaults), for: household, folder: folders[0], preface: "home")
		let stored = String(describing: defaults.persistentDomain(forName: suite))
		#expect(stored.contains("Household.veritas") && !stored.contains("Home|2026.veritas"), "a setting that doesn't follow a rename: \(stored)")
	}

	@Test func aBackupFolderInUseCanStillBeWrittenAfterTheMove() throws {
		let (defaults, suite, root, folders) = try scratch()
		defer {
			defaults.removePersistentDomain(forName: suite)
			try? FileManager.default.removeItem(at: root)
		}
		let home = URL(filePath: "/tmp/budgets/Home.veritas")
		let household = URL(filePath: "/tmp/budgets/Household.veritas")
		let settings = BookmarkedBudgetSettings(defaults: defaults)
		try settings.rememberBackupFolder(folders[0], for: home)
		try settings.rememberBackupFolder(folders[1], for: household)
		#expect(settings.ownBackupFolder(for: home) != nil && settings.ownBackupFolder(for: household) != nil)

		settings.moved(from: home, to: household)

		let folder = try #require(settings.ownBackupFolder(for: household))
		#expect(folder.lastPathComponent == "One", "the open budget's folder, not the one left behind at its new path")
		try Data("backup".utf8).write(to: folder.appending(path: "backup"))
		#expect(!settings.hasChosenOwnBackupFolder(for: home))
	}

	@Test func budgetsThatTradePathsTradeSettings() throws {
		let (defaults, suite, root, folders) = try scratch()
		defer {
			defaults.removePersistentDomain(forName: suite)
			try? FileManager.default.removeItem(at: root)
		}
		let home = URL(filePath: "/tmp/budgets/Home.veritas")
		let cabin = URL(filePath: "/tmp/budgets/Cabin.veritas")
		let settings = BookmarkedBudgetSettings(defaults: defaults)
		try fill(settings, for: home, folder: folders[0], preface: "home")
		try fill(settings, for: cabin, folder: folders[1], preface: "cabin")

		settings.moved([BudgetMove(from: home, to: cabin), BudgetMove(from: cabin, to: home)])

		expectFilled(settings, for: cabin, folder: folders[0], preface: "home")
		expectFilled(settings, for: home, folder: folders[1], preface: "cabin")
	}

	@Test func theSameMoveTwiceLosesNothing() throws {
		let (defaults, suite, root, folders) = try scratch()
		defer {
			defaults.removePersistentDomain(forName: suite)
			try? FileManager.default.removeItem(at: root)
		}
		let home = URL(filePath: "/tmp/budgets/Home.veritas")
		let household = URL(filePath: "/tmp/budgets/Household.veritas")
		let settings = BookmarkedBudgetSettings(defaults: defaults)
		try fill(settings, for: home, folder: folders[0], preface: "home")

		for _ in 1...2 { settings.moved(from: home, to: household) }

		expectFilled(settings, for: household, folder: folders[0], preface: "home")
	}

	@Test(arguments: 1...12)
	func aMoveACrashCutShortIsFinishedAtTheNextLaunch(writes: Int) throws {
		let (defaults, suite, root, folders) = try scratch()
		defer {
			defaults.removePersistentDomain(forName: suite)
			try? FileManager.default.removeItem(at: root)
		}
		let home = URL(filePath: "/tmp/budgets/Home.veritas")
		let household = URL(filePath: "/tmp/budgets/Household.veritas")
		let crashing = try #require(CrashingDefaults(suiteName: suite))
		let settings = BookmarkedBudgetSettings(defaults: crashing)
		try fill(settings, for: home, folder: folders[0], preface: "home")
		settings.setPins([.goal(id: "left behind")], for: household)
		crashing.writesLeft = writes
		settings.moved(from: home, to: household)

		let relaunched = BookmarkedBudgetSettings(defaults: defaults)
		relaunched.moved(from: home, to: household)

		expectFilled(relaunched, for: household, folder: folders[0], preface: "home")
	}

	@Test func aCopyGetsTheOriginalsPagesPinsAndLayoutAndNothingAboutItsBackups() throws {
		let (defaults, suite, root, folders) = try scratch()
		defer {
			defaults.removePersistentDomain(forName: suite)
			try? FileManager.default.removeItem(at: root)
		}
		let home = URL(filePath: "/tmp/budgets/Home.veritas")
		let copy = URL(filePath: "/tmp/budgets/Home copy.veritas")
		let settings = BookmarkedBudgetSettings(defaults: defaults)
		try fill(settings, for: home, folder: folders[0], preface: "home")
		settings.setStatementPacket(StatementPacket.standard(), for: copy, year: 2020)

		settings.copied(from: home, to: copy)

		#expect(settings.statementPackets(for: copy)[2025] == settings.statementPackets(for: home)[2025])
		#expect(settings.statementPackets(for: copy)[2020] == nil)
		#expect(settings.pins(for: copy) == [.goal(id: "home")] && settings.collapsedGroups(for: copy) == ["home"])
		#expect(settings.registerColumnWidths(for: copy, register: "all").fixed == ["amount": 140])
		#expect(!settings.hasChosenOwnBackupFolder(for: copy) && settings.backupSchedule(for: copy) == .daily)
		#expect(settings.snapshotRetention(for: copy) == nil && !settings.isSetupPending(for: copy))
		expectFilled(settings, for: home, folder: folders[0], preface: "home")
	}

	@Test func noFolderIsKnownUntilOneIsChosen() throws {
		let suite = TestDefaults.suite("veritas-settings")
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }
		let settings = BookmarkedBudgetSettings(defaults: defaults)

		#expect(settings.backupFolder() == nil)
		#expect(!settings.hasChosenBackupFolder())
		#expect(settings.ownBackupFolder(for: URL(filePath: "/tmp/budgets/any", directoryHint: .isDirectory)) == nil)
	}
}

/// Stops writing after `writesLeft` more changes, as an app that crashed does.
private final class CrashingDefaults: UserDefaults, @unchecked Sendable {
	var writesLeft = Int.max

	private func write(_ change: () -> Void) {
		guard writesLeft > 0 else { return }
		writesLeft -= 1
		change()
	}

	override func set(_ value: Any?, forKey name: String) { write { super.set(value, forKey: name) } }
	override func removeObject(forKey name: String) { write { super.removeObject(forKey: name) } }
}

private final class TestClock: @unchecked Sendable {
	private let lock = NSLock()
	private var time = Date(timeIntervalSince1970: 1_800_000_000)

	var now: @Sendable () -> Date { { [self] in lock.withLock { time } } }

	func advance(by seconds: TimeInterval) {
		lock.withLock { time += seconds }
	}
}
