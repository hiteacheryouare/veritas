import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// Closing a window in the middle of work, on perf-100k through the real
/// core: reports and previews are cancelled, exports and backups finish whole.
struct RealCoreClosingTests {
	@MainActor
	@Test(.timeLimit(.minutes(5))) func closingMidWorkCancelsTheWaitingReportAndPreviewAndFinishesTheExportAndBackupWhole() async throws {
		try await RealBudget.with("perf-100k") { budget in
			let workspace = budget.workspace
			let session = try #require(workspace.session)
			let document = try #require(workspace.overview?.document)
			_ = await (session as? CoreBudgetSession)?.saveDocument()
			let before = try Data(contentsOf: document)
			let backups = budget.budgets.appending(path: "Backups", directoryHint: .isDirectory)
			try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
			try await session.setBackupFolder(backups)
			let exported = budget.budgets.appending(path: "Household export.zip")
			let settings = CustomReportSettings(
				id: "r", name: "Spending", startDate: "2015-01", endDate: "2026-12", dateStatic: true,
				dateRange: "", totalMode: false, groupBy: .category, balanceType: .payment,
				sortBy: .descending, interval: .monthly, graphType: "BarGraph", showEmpty: false,
				showOffBudget: false, showHidden: false, showUncategorized: true, includeCurrent: true,
				trimIntervals: false, conditions: [], conditionsOr: false
			)
			let stagedBefore = await Self.staged(exported)

			let export = Task { try await session.exportActualZip(to: exported) }
			var inCore = false
			await eventually(every: .milliseconds(1)) {
				inCore = await !Self.staged(exported).subtracting(stagedBefore).isEmpty
				return inCore
			}
			let report = Task { try await session.forecast(today: "2026-12-17", scenarioIDs: []) }
			let preview = Task { try await session.previewCustomReport(settings, today: "2026-12-17") }
			let backup = Task { try await session.backUpNow(today: "2026-12-17") }
			for _ in 0..<20 { await Task.yield() }
			await workspace.closeBudget()

			func outcome<T>(_ result: Result<T, any Error>) -> String {
				switch result {
				case .success: "finished"
				case .failure(let error): if case FfiError.Cancelled = error { "cancelled" } else { "failed: \(error)" }
				}
			}
			let (reportOutcome, previewOutcome) = (outcome(await report.result), outcome(await preview.result))
			let (exportOutcome, backupOutcome) = (outcome(await export.result), outcome(await backup.result))
			#expect(inCore, "the export was in the core when the others queued")
			#expect(reportOutcome == "cancelled")
			#expect(previewOutcome == "cancelled")
			#expect(exportOutcome == "finished")
			#expect(backupOutcome == "finished")
			#expect(Self.unzipTests(exported), "the export is a whole zip")
			let budgetFolders = try FileManager.default.contentsOfDirectory(atPath: backups.path(percentEncoded: false))
			try #require(budgetFolders.count == 1, "\(budgetFolders)")
			let folder = backups.appending(path: budgetFolders[0], directoryHint: .isDirectory)
			let made = try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)).filter { !$0.hasPrefix(".veritas-budget-id") }
			let zip = try #require(made.first { $0.hasPrefix("2026-12-17-") && $0.hasSuffix(".zip") }, "\(made)")
			let copy = try #require(made.first { $0.hasPrefix("2026-12-17-") && $0.hasSuffix(".veritas") }, "\(made)")
			#expect(Self.unzipTests(folder.appending(path: zip)), "the backup zip is whole")
			#expect(made.count == 2, "only whole backups: \(made)")
			if case .valid = try readDocumentHeader(path: folder.appending(path: copy).path(percentEncoded: false)) {} else {
				Issue.record("the backup's document copy is whole")
			}
			#expect(try Data(contentsOf: document) == before, "closing leaves the budget's file as it was")
			let closedCleanly = try budget.library.workingCopies.all().allSatisfy(\.closedCleanly)
			#expect(closedCleanly)

			let reimported = budget.budgets.appending(path: "Reimported.veritas")
			let check = try await budget.library.importActualZip(exported, saveAs: reimported)
			#expect(try await check.overview().accounts.isEmpty == false, "the exported zip opens as a budget")
			await check.close()
		}
	}

	@MainActor
	@Test(.timeLimit(.minutes(5))) func closingStopsAReportAlreadyRunningAndClosesPromptly() async throws {
		// Daily by payee over thirty years runs for many minutes on perf-100k.
		try await RealBudget.with("perf-100k") { budget in
			let workspace = budget.workspace
			let session = try #require(workspace.session as? CoreBudgetSession)
			let settings = CustomReportSettings(
				id: "r", name: "Every day", startDate: "2000-01-01", endDate: "2030-12-31", dateStatic: true,
				dateRange: "", totalMode: false, groupBy: .payee, balanceType: .payment,
				sortBy: .descending, interval: .daily, graphType: "BarGraph", showEmpty: true,
				showOffBudget: true, showHidden: true, showUncategorized: true, includeCurrent: true,
				trimIntervals: false, conditions: [], conditionsOr: false
			)
			let preview = Task { try await session.previewCustomReport(settings, today: "2026-12-17") }
			await eventually { session.gate.readChecks.contains { $0 > 0 } }
			#expect(session.gate.readChecks.contains { $0 > 0 }, "the report is inside its evaluation")

			let started = ContinuousClock.now
			await workspace.closeBudget()
			let took = ContinuousClock.now - started

			let result = await preview.result
			guard case .failure(FfiError.Cancelled) = result else {
				Issue.record("the running report is cancelled: \(result)")
				return
			}
			#expect(took < .seconds(60), "closing waits for no report: \(took)")
		}
	}

	/// The temporary folders holding this export. Other tests export there at the same time. The folder can
	/// hold thousands of items, so this stays off the main actor, which every other test needs.
	@concurrent private static func staged(_ export: URL) async -> Set<String> {
		let temporary = FileManager.default.temporaryDirectory
		let names = (try? FileManager.default.contentsOfDirectory(atPath: temporary.path(percentEncoded: false))) ?? []
		// The name first: looking inside everything there takes longer than the export does.
		return Set(names.filter { $0.hasPrefix("export-") }.filter { name in
			let inside = (try? FileManager.default.contentsOfDirectory(atPath: temporary.appending(path: name).path(percentEncoded: false))) ?? []
			return inside.contains { $0.contains(export.lastPathComponent) }
		})
	}

	private static func unzipTests(_ zip: URL) -> Bool {
		let process = Process()
		process.executableURL = URL(filePath: "/usr/bin/unzip")
		process.arguments = ["-tq", zip.path(percentEncoded: false)]
		process.standardOutput = FileHandle.nullDevice
		process.standardError = FileHandle.nullDevice
		guard (try? process.run()) != nil else { return false }
		process.waitUntilExit()
		return process.terminationStatus == 0
	}
}
