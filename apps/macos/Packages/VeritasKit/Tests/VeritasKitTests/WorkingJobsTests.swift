import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// What the strip at the bottom of the window shows, and for how long.
@MainActor
struct WorkingJobsTests {
	private struct Broken: Error {}

	private let file = URL(filePath: "/tmp/Home Budget.json")
	private let said = Locked<[String]>([])

	private func makeJobs(noticeable: Int = 30, minimum: Int = 30, spoken: Int = 60, saved: Int = 80) -> WorkingJobs {
		let said = said
		return WorkingJobs(
			timing: .init(noticeable: .milliseconds(noticeable), minimum: .milliseconds(minimum), spoken: .milliseconds(spoken), saved: .milliseconds(saved))
		) { line in said.update { $0.append(line) } }
	}

	private func until(_ condition: () -> Bool) async -> Bool {
		for _ in 0..<1_000 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
		return condition()
	}

	@Test func aQuickJobNeverShows() async throws {
		let jobs = makeJobs(noticeable: 200)
		try await jobs.run("Undoing") { _ in }
		try await Task.sleep(for: .milliseconds(300))
		#expect(jobs.shown.isEmpty && said.value.isEmpty)
	}

	@Test func aLongJobShowsAndStaysLongEnoughToSee() async throws {
		let jobs = makeJobs(minimum: 250)
		let job = jobs.begin("Undoing")
		try #require(await until { !jobs.shown.isEmpty })
		let shown = ContinuousClock.now
		#expect(jobs.shown.map(\.line) == ["Undoing"] && !job.canCancel)
		jobs.end(job)
		#expect(!jobs.shown.isEmpty && job.isStopping)
		try #require(await until { jobs.shown.isEmpty })
		#expect(.now - shown >= .milliseconds(200))
	}

	@Test func aSavedFileShowsHoweverQuickItWasAndThenLeaves() async throws {
		let jobs = makeJobs(noticeable: 5_000)
		try await jobs.run("Exporting", saving: { _ in WorkingJobs.Saved(file) }) { _ in }
		#expect(jobs.shown.first?.saved?.file == file)
		#expect(said.value == [WorkingWords.saved("Home Budget.json")])
		#expect(await until { jobs.shown.isEmpty })
	}

	@Test func aSavedFileWaitsForThePointer() async throws {
		let jobs = makeJobs(saved: 60)
		jobs.show(.init(file))
		jobs.isHovered = true
		try await Task.sleep(for: .milliseconds(200))
		#expect(jobs.shown.count == 1)
		jobs.isHovered = false
		#expect(await until { jobs.shown.isEmpty })
	}

	@Test func onlyTheLastSavedFileShowsBesideWhatIsRunning() async throws {
		let jobs = makeJobs(saved: 60_000)
		jobs.show(.init(file))
		let running = jobs.begin("Exporting")
		try #require(await until { jobs.shown.count == 2 })
		jobs.show(.init(URL(filePath: "/tmp/Other.csv")))
		#expect(jobs.shown.compactMap { $0.saved?.file.lastPathComponent } == ["Other.csv"])
		#expect(jobs.shown.contains { $0 === running })
		jobs.end(running)
	}

	@Test func cancelStopsTheWorkAndNothingIsSaved() async throws {
		let jobs = makeJobs()
		let work = Task {
			try await jobs.run("Exporting", saving: { _ in WorkingJobs.Saved(file) }) { meter in
				while true {
					try await Task.sleep(for: .milliseconds(5))
					try meter.checkStopped()
				}
			}
		}
		try #require(await until { !jobs.shown.isEmpty })
		let job = try #require(jobs.shown.first)
		#expect(job.canCancel && !job.isStopping)
		job.cancel()
		#expect(job.isStopping)
		await #expect(throws: FfiError.Cancelled) { try await work.value }
		#expect(job.saved == nil)
		#expect(await until { jobs.shown.isEmpty })
	}

	@Test func aFailureLeavesTheStripAndReachesTheCaller() async throws {
		let jobs = makeJobs()
		await #expect(throws: Broken.self) {
			try await jobs.run("Exporting", saving: { _ in WorkingJobs.Saved(file) }) { _ in throw Broken() }
		}
		#expect(jobs.shown.isEmpty && said.value.isEmpty)
	}

	@Test func voiceOverHearsALongJobStartAndFinish() async throws {
		let jobs = makeJobs()
		let job = jobs.begin("Undoing")
		try #require(await until { !said.value.isEmpty })
		#expect(said.value == ["Undoing"])
		jobs.end(job)
		#expect(said.value == ["Undoing", WorkingWords.finished])
	}

	@Test func aMeterNeverGoesBackwards() {
		let meter = WorkMeter()
		#expect(meter.amount == nil)
		meter.move(to: WorkAmount(done: 5, total: 10))
		meter.move(to: WorkAmount(done: 3, total: 10))
		#expect(meter.amount == WorkAmount(done: 5, total: 10) && meter.amount?.fraction == 0.5)
	}
}

/// The counts on the strip come from the core, and stopping there leaves no file and no change.
@MainActor
struct CoreProgressTests {
	@Test func anExportCountsItsRowsThroughTheCore() async throws {
		try await RealBudget.with { budget in
			let session = try #require(budget.workspace.session)
			let meter = WorkMeter()
			var heard: [WorkAmount] = []
			let watching = Task { @MainActor in
				while !Task.isCancelled {
					if let amount = meter.amount, amount != heard.last { heard.append(amount) }
					await Task.yield()
				}
			}
			let file = try await meter.measure { try await session.exportJson() }
			#expect(!file.bytes.isEmpty)
			for _ in 0..<200 where meter.amount?.fraction != 1 { try await Task.sleep(for: .milliseconds(5)) }
			watching.cancel()
			let last = try #require(meter.amount)
			#expect(last.total > 100 && last.done == last.total, "the core counted every row: \(last)")
			#expect(heard.allSatisfy { $0.total == last.total })
		}
	}

	@Test func aStoppedActualExportLeavesTheFileThatWasThere() async throws {
		try await RealBudget.with { budget in
			let destination = budget.budgets.appending(path: "Export.zip")
			let before = Data("already here".utf8)
			try before.write(to: destination)
			let export = Task { await budget.workspace.exportActualZip(to: destination) }
			let stopped = Task { @MainActor in
				while !Task.isCancelled, budget.workspace.working.jobs.isEmpty { await Task.yield() }
				budget.workspace.working.jobs.first?.cancel()
			}
			await export.value
			stopped.cancel()
			#expect(try Data(contentsOf: destination) == before)
			#expect(budget.workspace.alert == nil, "stopping isn't a failure")
			#expect(budget.workspace.working.shown.allSatisfy { $0.saved == nil })
			await budget.workspace.exportActualZip(to: destination)
			#expect(try Data(contentsOf: destination) != before)
			#expect(budget.workspace.working.shown.first?.saved?.file == destination)
		}
	}

	@Test func aStoppedImportLeavesTheBudgetAsItWas() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let session = try #require(workspace.session)
			let accounts = try #require(await workspace.report { try await $0.accounts() }).accounts
			let account = try #require(accounts.first)
			let model = ImportTransactionsModel(workspace: workspace, file: Self.statement(rows: 2_000), fileName: "bank.qif", accountID: account.id, accountName: account.name)
			await model.load()
			try #require(model.canApply, "\(model.problem ?? "nothing to import")")
			let (before, step) = (try await session.exportJson().bytes, workspace.stepCount)
			let stopping = Task { @MainActor in
				while !Task.isCancelled, !model.isApplying { await Task.yield() }
				model.stopApplying()
			}
			#expect(await !model.apply())
			stopping.cancel()
			#expect(model.problem == nil && !model.isApplying && workspace.alert == nil)
			#expect(workspace.stepCount == step)
			#expect(try await session.exportJson().bytes.count == before.count)
			#expect(await model.apply(), "it can go ahead afterwards: \(model.problem ?? "")")
			#expect(workspace.stepCount == step + 1)
			for _ in 0..<200 where model.meter.amount == nil { try await Task.sleep(for: .milliseconds(5)) }
			#expect(model.meter.amount.map { $0.total >= 2_000 } == true)
		}
	}

	@Test func theBudgetCheckSaysItIsRunningFromTheClick() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			#expect(!workspace.isCheckingBudget)
			workspace.showIntegrityReport()
			#expect(workspace.isCheckingBudget)
			for _ in 0..<2_000 where workspace.isCheckingBudget { try await Task.sleep(for: .milliseconds(5)) }
			#expect(!workspace.isCheckingBudget)
		}
	}

	static func statement(rows: Int) -> Data {
		Data(("!Type:Bank\n" + (0..<rows).map { "D11/\($0 % 28 + 1)/2026\nT-\($0 % 90 + 1).\(10 + $0 % 90)\nPCorner Shop \($0)\n^\n" }.joined()).utf8)
	}
}
