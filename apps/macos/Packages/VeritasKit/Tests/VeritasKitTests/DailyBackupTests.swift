import Foundation
import Testing
@testable import VeritasKit

/// R-REL-4: the first open or save of each local day starts the backup, and
/// nothing else does. The clock is a box the test moves.
struct DailyBackupTests {
	private final class Day: Sendable {
		private let stored = Locked("2026-12-14")
		var value: String { stored.value }
		func set(_ day: String) { stored.set(day) }
	}

	private actor Runs {
		private(set) var days: [String] = []
		private var answers: [DailyOutcome]
		private var gate: CheckedContinuation<Void, Never>?
		private var hold = false

		init(answers: [DailyOutcome] = []) { self.answers = answers }

		func holdNextRun() { hold = true }

		func run(_ day: String) async -> DailyOutcome {
			days.append(day)
			if hold {
				await withCheckedContinuation { gate = $0 }
			}
			return answers.isEmpty ? .settled : answers.removeFirst()
		}

		func release() {
			hold = false
			gate?.resume()
			gate = nil
		}
	}

	private func backup(_ day: Day, _ runs: Runs) -> DailyBackup {
		DailyBackup(today: { day.value }) { await runs.run($0) }
	}

	@Test func theFirstOpenOrSaveOfTheDayRunsAndTheRestOfTheDayDoesnt() async {
		let day = Day()
		let runs = Runs()
		let daily = backup(day, runs)
		await daily.fire()?.value
		await daily.fire()?.value
		await daily.fire()?.value
		#expect(await runs.days == ["2026-12-14"])
	}

	@Test func theNextLocalDayRunsAgainAndAskedForThatDay() async {
		let day = Day()
		let runs = Runs()
		let daily = backup(day, runs)
		await daily.fire()?.value
		day.set("2026-12-15")
		await daily.fire()?.value
		await daily.fire()?.value
		#expect(await runs.days == ["2026-12-14", "2026-12-15"])
	}

	@Test func aDayThatWasntSettledIsTriedAgainAtTheNextTrigger() async {
		// A folder that isn't connected yet, or none chosen: the day stays open.
		let day = Day()
		let runs = Runs(answers: [.notAttempted, .notAttempted, .settled])
		let daily = backup(day, runs)
		await daily.fire()?.value
		await daily.fire()?.value
		await daily.fire()?.value
		await daily.fire()?.value
		#expect(await runs.days.count == 3)
	}

	@Test func aTriggerNeverWaitsForTheBackupAndNeverStartsASecondOne() async {
		let day = Day()
		let runs = Runs()
		await runs.holdNextRun()
		let daily = backup(day, runs)

		let running = await daily.fire()
		daily.noteOpenOrSave()
		let again = await daily.fire()
		#expect(running != nil && again != nil, "the trigger came back while the run was still held")

		await runs.release()
		await running?.value
		await daily.fire()?.value
		#expect(await runs.days == ["2026-12-14"])
	}

	@Test func aRunThatStraddlesMidnightSettlesTheDayItStartedOn() async {
		let day = Day()
		let runs = Runs()
		await runs.holdNextRun()
		let daily = backup(day, runs)
		let running = await daily.fire()
		day.set("2026-12-15")
		await runs.release()
		await running?.value

		await daily.fire()?.value
		#expect(await runs.days == ["2026-12-14", "2026-12-15"])
	}

	@Test func theDayIsTheLocalCalendarDayThroughDaylightSavingAndLateEvenings() async throws {
		// New York: 2026-03-08 is 23 hours long, 2026-11-01 is 25, and 8pm on
		// 2026-12-14 is already 2026-12-15 in UTC.
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
		let newYork = calendar
		let now = Locked(Date.distantPast)
		let runs = Runs()
		let daily = DailyBackup(today: { WorkspaceModel.today(now.value, calendar: newYork) }) { await runs.run($0) }
		func at(_ iso: String) async {
			now.set(ISO8601DateFormatter().date(from: iso)!)
			await daily.fire()?.value
		}

		await at("2026-03-07T23:59:00-05:00")
		await at("2026-03-08T01:59:00-05:00")
		await at("2026-03-08T03:00:00-04:00")
		await at("2026-03-08T23:59:00-04:00")
		await at("2026-11-01T00:30:00-04:00")
		await at("2026-11-01T01:30:00-04:00")
		await at("2026-11-01T01:30:00-05:00")
		await at("2026-11-01T23:59:00-05:00")
		await at("2026-11-02T00:00:30-05:00")
		await at("2026-12-14T20:00:00-05:00")
		await at("2026-12-14T23:59:59-05:00")

		#expect(await runs.days == ["2026-03-07", "2026-03-08", "2026-11-01", "2026-11-02", "2026-12-14"])
	}

	@Test func aRunThatWroteNothingIsntRetriedForThirtyMinutesAtEverySave() async {
		let day = Day()
		let runs = Runs(answers: [.failed, .failed, .settled])
		let clock = Locked(Date(timeIntervalSince1970: 1_800_000_000))
		let daily = DailyBackup(today: { day.value }, now: { clock.value }) { await runs.run($0) }
		await daily.fire()?.value
		clock.set(clock.value.addingTimeInterval(29 * 60))
		await daily.fire()?.value
		await daily.fire()?.value
		#expect(await runs.days.count == 1, "saves in the half hour after a failure start nothing")

		clock.set(clock.value.addingTimeInterval(2 * 60))
		await daily.fire()?.value
		#expect(await runs.days.count == 2, "the next open or save after thirty minutes tries again")
		await daily.fire()?.value
		#expect(await runs.days.count == 2, "and the half hour starts over from that failure")

		clock.set(clock.value.addingTimeInterval(31 * 60))
		await daily.fire()?.value
		await daily.fire()?.value
		#expect(await runs.days.count == 3, "a run that works settles the day")
	}

	@Test func aNewFolderOrScheduleRunsEvenWhenTodayWasSettledOrFailed() async {
		let day = Day()
		let runs = Runs(answers: [.settled, .failed, .settled])
		let scope = Locked("/one|daily")
		let daily = DailyBackup(today: { day.value }, scope: { scope.value }) { await runs.run($0) }
		await daily.fire()?.value
		await daily.fire()?.value
		#expect(await runs.days.count == 1)

		scope.set("/two|daily")
		await daily.fire()?.value
		#expect(await runs.days.count == 2, "the folder changed partway through the day")

		scope.set("/two|weekly")
		await daily.fire()?.value
		#expect(await runs.days.count == 3, "so did the schedule, and it isn't held back by the other folder's failure")
	}
}
