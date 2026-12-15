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

	private func model() -> BudgetSettingsModel {
		let day = day
		return BudgetSettingsModel(session: session, local: local, today: { day.value }) { _ in }
	}

	/// The save-triggered run starts on its own task, so a test waits for the count it expects.
	private func waitForBackups(_ count: Int) async {
		var turns = 0
		while session.backups < count, turns < 5_000 {
			await Task.yield()
			turns += 1
		}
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
		local.setBackupSchedule(.off)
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
}
