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
		private var answers: [Bool]
		private var gate: CheckedContinuation<Void, Never>?
		private var hold = false

		init(answers: [Bool] = []) { self.answers = answers }

		func holdNextRun() { hold = true }

		func run(_ day: String) async -> Bool {
			days.append(day)
			if hold {
				await withCheckedContinuation { gate = $0 }
			}
			return answers.isEmpty ? true : answers.removeFirst()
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
		let runs = Runs(answers: [false, false, true])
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
}
