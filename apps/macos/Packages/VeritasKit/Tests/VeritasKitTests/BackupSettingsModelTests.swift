import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// R-REL-4: when the daily backup runs, and what shows while there's nowhere to put it.
@MainActor
struct BackupSettingsModelTests {
	private final class Day: Sendable {
		private let stored = Locked("2026-12-14")
		var value: String { stored.value }
		func set(_ day: String) { stored.set(day) }
	}

	private let local = InMemoryBudgetSettings()
	private let day = Day()
	private let session = MaintainedSession()
	private let budget = URL(filePath: "/tmp/budget", directoryHint: .isDirectory)
	private let clock = Locked(Date(timeIntervalSince1970: 1_800_000_000))

	private func model() -> BudgetSettingsModel {
		let day = day
		let clock = clock
		return BudgetSettingsModel(session: session, local: local, budget: budget, today: { day.value }, now: { clock.value }) { _ in }
	}

	/// The save-triggered run starts on its own task, so a test waits for the count it expects.
	private func waitForBackups(_ count: Int) async {
		await eventually(every: .milliseconds(1)) { session.backups >= count }
	}

	@Test func aSaveOnANewDayBacksUpAgainAndASecondSaveTheSameDayDoesnt() async throws {
		try local.rememberBackupFolder(URL(filePath: "/backups"))
		let settings = model()
		await settings.connectBackupFolder()
		await settings.startDailyBackups()
		await settings.daily.fire()?.value
		#expect(session.backups == 1)

		session.saved?()
		await settings.daily.fire()?.value
		#expect(session.backups == 1)

		day.set("2026-12-15")
		session.saved?()
		await waitForBackups(2)
		await settings.daily.fire()?.value
		#expect(session.backups == 2)
		#expect(session.backedUpDays == ["2026-12-14", "2026-12-15"])
	}

	@Test func choosingAFolderBacksUpAtOnce() async throws {
		let settings = model()
		await settings.connectBackupFolder()
		await settings.startDailyBackups()
		await settings.daily.fire()?.value
		#expect(session.backups == 0, "no folder yet, so nothing to do")

		await settings.chooseBackupFolder(URL(filePath: "/backups"))
		await waitForBackups(1)
		await settings.daily.fire()?.value
		#expect(session.backups == 1)
	}

	@Test func theBannerAsksUntilAFolderIsSet() async throws {
		let settings = model()
		#expect(!settings.needsBackupFolder, "not until the status has been read")
		await settings.connectBackupFolder()
		#expect(settings.needsBackupFolder)

		settings.setSchedule(.off)
		#expect(!settings.needsBackupFolder, "backups turned off, so nothing to ask")
		settings.setSchedule(.daily)
		#expect(settings.needsBackupFolder)

		await settings.chooseBackupFolder(URL(filePath: "/backups"))
		#expect(!settings.needsBackupFolder)
	}

	@Test func turningBackupsOffStopsTheDailyRun() async throws {
		try local.rememberBackupFolder(URL(filePath: "/backups"))
		local.setBackupSchedule(.off, for: budget)
		let settings = model()
		await settings.connectBackupFolder()
		await settings.startDailyBackups()
		await settings.daily.fire()?.value
		session.saved?()
		await settings.daily.fire()?.value
		#expect(session.backups == 0)
	}

	@Test func backUpNowRunsEvenWhenTodaysBackupExists() async throws {
		try local.rememberBackupFolder(URL(filePath: "/backups"))
		let settings = model()
		await settings.connectBackupFolder()
		await settings.startDailyBackups()
		await settings.daily.fire()?.value
		await settings.backUpNow(today: "2026-12-14")
		#expect(session.backups == 2)
	}

	@Test func aBudgetsOwnFolderBeatsTheDefaultAndClearingItGoesBack() async throws {
		try local.rememberBackupFolder(URL(filePath: "/default"))
		let settings = model()
		await settings.connectBackupFolder()
		#expect(settings.folderState == .folder(URL(filePath: "/default")))
		#expect(!settings.hasOwnFolder)

		await settings.chooseBackupFolder(URL(filePath: "/mine"))
		#expect(settings.folderState == .folder(URL(filePath: "/mine")))
		#expect(settings.hasOwnFolder)
		#expect(session.backupFolder?.path(percentEncoded: false) == "/mine", "the core backs up into it")

		await settings.chooseBackupFolder(nil)
		#expect(settings.folderState == .folder(URL(filePath: "/default")))
		#expect(!settings.hasOwnFolder)
	}

	@Test func theDefaultFolderServesEveryBudgetWithoutOne() async throws {
		let settings = model()
		await settings.connectBackupFolder()
		#expect(settings.needsBackupFolder)

		await settings.chooseDefaultBackupFolder(URL(filePath: "/default"))

		#expect(!settings.needsBackupFolder)
		let other = URL(filePath: "/tmp/other", directoryHint: .isDirectory)
		#expect(local.backupFolderState(for: other) == .folder(URL(filePath: "/default")))
	}

	@Test func aFolderThatCantBeReachedSaysSoAndIsntTheChooseAFolderBanner() async throws {
		try local.rememberBackupFolder(URL(filePath: "/Volumes/Drive/Backups"))
		local.setFoldersReachable(false)
		let settings = model()
		await settings.connectBackupFolder()

		#expect(settings.folderIsUnavailable)
		#expect(!settings.needsBackupFolder)

		local.setFoldersReachable(true)
		await settings.connectBackupFolder()
		#expect(!settings.folderIsUnavailable)
	}

	@Test func aDriveBackAfterLaunchIsUsedAtTheNextTrigger() async throws {
		try local.rememberBackupFolder(URL(filePath: "/Volumes/Drive/Backups"))
		local.setFoldersReachable(false)
		let settings = model()
		await settings.connectBackupFolder()
		await settings.startDailyBackups()
		await settings.daily.fire()?.value
		#expect(session.backups == 0)

		local.setFoldersReachable(true)
		await settings.daily.fire()?.value
		#expect(session.backups == 1)
		#expect(session.backupFolder?.path(percentEncoded: false) == "/Volumes/Drive/Backups")
	}

	@Test func aWeeklyScheduleAsksTheCoreForTheWeek() async throws {
		try local.rememberBackupFolder(URL(filePath: "/backups"))
		let settings = model()
		settings.setSchedule(.weekly)
		await settings.connectBackupFolder()
		await settings.daily.fire()?.value
		#expect(session.weeklyAsked == [true])
		#expect(local.backupSchedule(for: budget) == .weekly)
	}

	@Test func aRunThatWroteNothingIsntRepeatedAtEverySaveButIsRetriedAfterHalfAnHour() async throws {
		try local.rememberBackupFolder(URL(filePath: "/backups"))
		session.wroteNothing = true
		let settings = model()
		await settings.connectBackupFolder()
		await settings.startDailyBackups()
		await settings.daily.fire()?.value
		await settings.daily.fire()?.value
		await settings.daily.fire()?.value
		#expect(session.backups == 1)

		clock.set(clock.value.addingTimeInterval(31 * 60))
		session.wroteNothing = false
		await settings.daily.fire()?.value
		#expect(session.backups == 2)
	}

	private final class Kept {
		var value: [String: String] = [:]
	}

	private func opened(_ kept: Kept) -> NoticeDismissals {
		NoticeDismissals(kept: kept.value) { kept.value = $0 }
	}

	@Test func oneCloseIsEnoughAndTheReminderComesBackOnlyWhenABackupCouldntRun() async throws {
		let kept = Kept()
		let settings = model()
		await settings.connectBackupFolder()
		await settings.startDailyBackups()
		await settings.daily.fire()?.value
		#expect(settings.missedBackup == "2026-12-14")

		let ask = try #require(settings.folderReminder(opened(kept)))
		#expect(ask.id == BackupFolderReminder.askID)
		#expect(ask.message == BackupWords.folderBanner)
		ask.close()

		session.saved?()
		await settings.daily.fire()?.value
		#expect(settings.folderReminder(opened(kept)) == nil, "the same day's backup was the one already asked about")
		#expect(settings.folderReminder(opened(kept)) == nil, "and opening the budget again doesn't ask again")

		day.set("2026-12-15")
		#expect(settings.folderReminder(opened(kept)) == nil, "a new day, but no backup has come due yet")
		await settings.daily.fire()?.value
		let missed = try #require(settings.folderReminder(opened(kept)))
		#expect(missed.id == BackupFolderReminder.missedID)
		#expect(missed.message == BackupWords.folderMissed)
		missed.close()
		#expect(settings.folderReminder(opened(kept)) == nil)

		day.set("2026-12-16")
		await settings.daily.fire()?.value
		#expect(settings.folderReminder(opened(kept))?.id == BackupFolderReminder.missedID, "each day's missed backup is its own")
	}

	@Test func aWeeklyBackupMissedComesBackOnceAWeek() async throws {
		let kept = Kept()
		let settings = model()
		settings.setSchedule(.weekly)
		await settings.connectBackupFolder()
		await settings.daily.fire()?.value
		try #require(settings.folderReminder(opened(kept))).close()

		day.set("2026-12-20")
		await settings.daily.fire()?.value
		#expect(settings.folderReminder(opened(kept)) == nil, "Sunday is still the week of the 14th")

		day.set("2026-12-21")
		await settings.daily.fire()?.value
		#expect(settings.folderReminder(opened(kept))?.id == BackupFolderReminder.missedID)
	}

	@Test func choosingAFolderFromTheReminderRunsTheBackupThatsDueAtOnce() async throws {
		let kept = Kept()
		let settings = model()
		await settings.connectBackupFolder()
		await settings.startDailyBackups()
		await settings.daily.fire()?.value
		#expect(session.backups == 0)

		await settings.chooseFolderFromBanner(URL(filePath: "/backups"))
		await waitForBackups(1)
		#expect(session.backedUpDays == ["2026-12-14"])
		#expect(local.backupFolder()?.path(percentEncoded: false) == "/backups", "with no folder of its own, the budget uses the Mac's default")
		#expect(settings.folderReminder(opened(kept)) == nil)
	}
}
