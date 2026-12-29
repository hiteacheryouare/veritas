import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// The autosave timer against a clock whose sleep ignores cancellation and
/// returns only when the test lets it, so a timer cancelled mid-sleep still
/// reaches `fire()`, as one cancelled just after its sleep would.
struct AutosaveTimerTests {
	@Test func aTimerThatWakesAfterTheWindowClosedNeverSaves() async throws {
		let folder = try Self.folder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let copy = CountingCopy()
		let wake = WakeOnCue()
		let autosave = Autosave(saver: Self.saver(in: folder, copy: copy), clock: wake.clock)

		await autosave.committed()
		let timer = try #require(await autosave.timer)
		await wake.untilAsleep()
		#expect(await autosave.closeOut(), "the commit is still unsaved")
		wake.wake()
		await timer.value

		#expect(copy.writes == 0, "nothing is saved once the window refuses commands")
	}

	@Test func aTimerThatWakesWhileTheWindowIsOpenSaves() async throws {
		let folder = try Self.folder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let copy = CountingCopy()
		let wake = WakeOnCue()
		let autosave = Autosave(saver: Self.saver(in: folder, copy: copy), clock: wake.clock)

		await autosave.committed()
		let timer = try #require(await autosave.timer)
		await wake.untilAsleep()
		wake.wake()
		await timer.value

		#expect(copy.writes == 1)
		_ = await autosave.closeOut()
	}

	private static func folder() throws -> URL {
		let folder = URL.temporaryDirectory.appending(path: "veritas-autosave-\(UUID().uuidString)", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: folder.appending(path: "w"), withIntermediateDirectories: true)
		return folder
	}

	private static func saver(in folder: URL, copy: CountingCopy) -> DocumentSaver {
		let binding = DocumentBinding(
			id: "w", budgetID: "b", bookmark: Data([1]), documentPath: folder.appending(path: "Household.veritas").path(percentEncoded: false),
			lastGeneration: "g0", closedCleanly: false
		)
		return DocumentSaver(binding: binding, store: BindingStore(root: folder), files: SystemDocumentFiles(), copy: copy)
	}
}

/// A working copy that counts the saves that reach it and writes nothing.
private final class CountingCopy: DocumentWorkingCopy, @unchecked Sendable {
	private let count = Locked(0)
	var writes: Int { count.value }

	func writeDocument(to url: URL, device: String) async throws -> DocumentHeader {
		count.update { $0 += 1 }
		throw DocumentError.io("not written in this test")
	}

	func recordSaved(_ header: DocumentHeader) async throws {}
	func renamed(to name: String) async throws {}
}

/// A save clock whose sleep returns when the test says, cancelled or not.
private final class WakeOnCue: Sendable {
	private struct State {
		var sleeper: CheckedContinuation<Void, Never>?
		var watcher: CheckedContinuation<Void, Never>?
	}

	private let state = Locked(State())

	var clock: SaveClock {
		SaveClock(now: { ContinuousClock.now }) { [state] _ in
			await withCheckedContinuation { continuation in
				var watcher: CheckedContinuation<Void, Never>?
				state.update { state in
					state.sleeper = continuation
					watcher = state.watcher
					state.watcher = nil
				}
				watcher?.resume()
			}
		}
	}

	func untilAsleep() async {
		await withCheckedContinuation { continuation in
			var asleep = false
			state.update { state in
				asleep = state.sleeper != nil
				if !asleep { state.watcher = continuation }
			}
			if asleep { continuation.resume() }
		}
	}

	func wake() {
		var sleeper: CheckedContinuation<Void, Never>?
		state.update { state in
			sleeper = state.sleeper
			state.sleeper = nil
		}
		sleeper?.resume()
	}
}

/// Closing a window cancels the long reads under way and waits for the rest.
struct CommandGateTests {
	@Test func closingCancelsALongReadAndWaitsForItToLeave() async throws {
		let gate = CommandGate()
		let report = CancelToken()
		try gate.enter(cancelling: report)
		let closed = Locked(false)
		let closing = Task {
			await gate.close()
			closed.set(true)
		}
		while !report.isCancelled() {
			try await Task.sleep(for: .milliseconds(1))
		}
		#expect(!closed.value, "a cancelled read still leaves before the close goes on")
		#expect(throws: FfiError.self) { try gate.enter() }
		gate.leave(cancelling: report)
		await closing.value
		#expect(closed.value)
	}

	@Test func closingASessionLeavesAnExportToFinishAndCancelsAReport() async throws {
		let scratch = URL.temporaryDirectory.appending(path: "veritas-gate-\(UUID().uuidString)", directoryHint: .isDirectory)
		defer { try? FileManager.default.removeItem(at: scratch) }
		let library = CoreBudgetLibrary(workingCopies: scratch.appending(path: "WorkingCopies", directoryHint: .isDirectory))
		let budget = NewBudget(
			name: "Household", currencyCode: "USD", numberStyle: .commaDot,
			accounts: [], hasRetirementPlan: false, hasHealthSavingsAccount: false
		)
		let core = try #require(try await library.createBudget(budget, saveAs: scratch.appending(path: "Household.veritas")) as? CoreBudgetSession)
		let gate = core.gate
		let report = Task {
			try await core.gatedCancellable { token in
				await eventually { token.isCancelled() }
				return token.isCancelled()
			}
		}
		let export = Task {
			try await core.gatedCancellable(waitsOnClose: true) { token in
				_ = try await report.value
				return token.isCancelled()
			}
		}
		await eventually { gate.inFlight == 2 }

		await core.close()

		#expect(try await export.value == false, "the export the person asked for runs to the end")
		#expect(try await report.value == true, "the report is told to stop")
	}
}
