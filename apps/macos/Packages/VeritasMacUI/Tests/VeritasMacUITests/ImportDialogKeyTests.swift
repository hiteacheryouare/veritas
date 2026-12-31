import AppKit
import SwiftUI
import Testing
import VeritasCore
@testable import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// Esc and Return in the three import dialogs, through the real takeover and the
/// real core: Esc leaves the budget as it was at any step, and Return walks the
/// steps and imports, so the rows land in the account.
@MainActor
@Suite(.serialized, .processGlobals)
struct ImportDialogKeyTests {
	typealias J = TakeoverJourneyTests

	// MARK: Bank file

	@Test func escClosesTheBankFileImportAndAddsNothing() async throws {
		try await withAllFeaturesBudget { workspace in
			let before = try await rowIDs(workspace)
			let model = try bankFileModel(workspace)
			let window = TakeoverWindow(size: CGSize(width: 1100, height: 760)) { PresentedOnce(size: ImportTransactionsSheet.size) { ImportTransactionsSheet(model: model) } }
			defer { window.close() }
			try #require(await window.until { model.canApply }, "the file reads: \(String(describing: model.problem))")
			await window.settle(0.3)

			await window.press(.escape)

			#expect(await window.until { window.center.entries.isEmpty })
			#expect(try await rowIDs(workspace) == before, "Esc imported nothing")
		}
	}

	@Test func returnInTheBankFileImportAddsTheFilesRowsToTheAccount() async throws {
		try await withAllFeaturesBudget { workspace in
			let before = try await rowIDs(workspace)
			let model = try bankFileModel(workspace)
			let window = TakeoverWindow(size: CGSize(width: 1100, height: 760)) { PresentedOnce(size: ImportTransactionsSheet.size) { ImportTransactionsSheet(model: model) } }
			defer { window.close() }
			try #require(await window.until { model.canApply }, "the file reads: \(String(describing: model.problem))")
			await window.settle(0.3)
			let adding = model.addCount
			try #require(adding > 0)

			await window.press(.return)

			#expect(await window.until { window.center.entries.isEmpty }, "Return imports and closes: \(String(describing: model.problem))")
			let after = try await rowIDs(workspace)
			#expect(after.count == before.count + adding, "\(adding) rows were promised")
			#expect(before.isSubset(of: after))
		}
	}

	// MARK: CSV with a column mapping

	@Test func escAtTheMapperAndAtTheReviewImportsNothing() async throws {
		for steps in [0, 1] {
			try await withAllFeaturesBudget { workspace in
				let before = try await rowIDs(workspace)
				let model = csvModel(workspace)
				let window = TakeoverWindow(size: CGSize(width: 1100, height: 760)) { PresentedOnce(size: .large) { CsvImportSheet(model: model) } }
				defer { window.close() }
				try await map(model, in: window)
				if steps == 1 {
					await window.press(.return)
					try #require(await window.until { model.step == .review }, "Return continues from the mapper")
					await window.settle(0.3)
				}

				await window.press(.escape)

				#expect(await window.until { window.center.entries.isEmpty }, "Esc closes at step \(model.step)")
				#expect(try await rowIDs(workspace) == before, "Esc at step \(model.step) imported nothing")
			}
		}
	}

	@Test func returnMapsReviewsAndImportsTheCSVIntoTheAccount() async throws {
		try await withAllFeaturesBudget { workspace in
			let before = try await rowIDs(workspace)
			let model = csvModel(workspace)
			let window = TakeoverWindow(size: CGSize(width: 1100, height: 760)) { PresentedOnce(size: .large) { CsvImportSheet(model: model) } }
			defer { window.close() }
			try await map(model, in: window)

			await window.press(.return)
			try #require(await window.until { model.step == .review }, "Return continues from the mapper: \(String(describing: model.problem))")
			try #require(await window.until { model.canApply })
			await window.settle(0.3)
			await window.press(.return)

			#expect(await window.until { window.center.entries.isEmpty }, "Return imports and closes: \(String(describing: model.problem))")
			let after = try await rowIDs(workspace)
			#expect(after.count == before.count + 3)
			let payees = try await rows(workspace).filter { !before.contains($0.id) }.map(\.payeeName)
			#expect(Set(payees) == ["Corner Cafe", "Fernwood Market", "Payroll"], "\(payees)")
		}
	}

	// MARK: YNAB

	@Test func returnWalksTheYNABStepsAndSavesTheBudget() async throws {
		try await withYnab { workspace, panels, model in
			let window = presentYnab(workspace)
			defer { window.close() }
			try #require(await window.until { !model.currencies.isEmpty })
			model.choose(currency: "USD")
			await model.settle()
			try await window.waitForTextFocus()
			try await window.selectAllAndType("From YNAB by keys")
			await model.settle()
			try #require(await window.until { model.canContinue }, "\(model.blockers)")

			await window.press(.return)
			try #require(await window.until { model.step == .accounts }, "Return continues from the basics")
			model.setKind(.checking, for: "Checking")
			model.setKind(.savings, for: "Savings")
			await model.settle()
			try #require(await window.until { model.canContinue })
			await window.press(.return)
			try #require(await window.until { model.step == .categories })
			try #require(await window.until { model.canContinue })
			await window.press(.return)
			try #require(await window.until { model.step == .review })
			try #require(await window.until { model.canCreate })
			await window.press(.return)

			try #require(await window.until { workspace.ynabImport == nil && workspace.onboarding?.canContinue == true }, "Return goes on to the save step: \(String(describing: model.problem))")
			let flow = try #require(workspace.onboarding)
			#expect(window.center.entries.isEmpty && flow.step == .save && workspace.phase == .empty && panels.asked.isEmpty)

			let page = TakeoverWindow(size: CGSize(width: 1280, height: 800)) { OnboardingView(flow: flow, chooseZip: {}) }
			defer { page.close() }
			_ = try await ConfirmButtonPressTests.enabled("onboarding.save", in: page)
			await page.settle(0.6)
			await page.press(.return)
			#expect(await page.until { workspace.phase == .open }, "Return is Save…: \(String(describing: flow.saveFailure))")
			#expect(panels.asked == ["From YNAB by keys.veritas"] && workspace.overview?.document.lastPathComponent == "From YNAB by keys.veritas")
			let accounts = try #require(await workspace.report { try await $0.accounts() }).accounts.map(\.name)
			#expect(Set(accounts) == ["Checking", "Savings"], "\(accounts)")
		}
	}

	@Test func escAfterTheFirstStepOfYNABCreatesNothing() async throws {
		try await withYnab { workspace, _, model in
			let window = presentYnab(workspace)
			defer { window.close() }
			try #require(await window.until { !model.currencies.isEmpty })
			model.choose(currency: "USD")
			await model.settle()
			try #require(await window.until { model.canContinue })
			await window.settle(0.3)
			await window.press(.return)
			try #require(await window.until { model.step == .accounts })
			await window.settle(0.3)

			await window.press(.escape)

			#expect(await window.until { workspace.ynabImport == nil && window.center.entries.isEmpty })
			await window.settle(0.5)
			#expect(workspace.phase != .open, "no budget was created or opened")
		}
	}

	// MARK: A second Return

	/// The Return that opened it, still arriving.
	@Test func aSecondReturnNeverImportsTheBankFileItOpened() async throws {
		try await withAllFeaturesBudget { workspace in
			try await PinnedClock.hold { clock in
				let before = try await rowIDs(workspace)
				let model = try bankFileModel(workspace)
				let window = TakeoverWindow(size: CGSize(width: 1100, height: 760)) { PresentedOnce(size: ImportTransactionsSheet.size) { ImportTransactionsSheet(model: model) } }
				defer { window.close() }
				_ = try await ConfirmButtonPressTests.enabled("import.apply", in: window)
				await clock.pressAgain(.return, in: window)
				await window.settle(0.6)
				#expect(window.center.entries.count == 1)
				#expect(try await rowIDs(workspace) == before, "nobody has read the rows yet")

				clock.moveOn()
				await clock.press(.return, in: window)
				#expect(await window.until { window.center.entries.isEmpty }, "a Return of its own imports")
				#expect(try await rowIDs(workspace).count == before.count + model.addCount)
			}
		}
	}

	@Test func aSecondReturnNeverImportsTheCSVItsFirstBroughtUp() async throws {
		try await withAllFeaturesBudget { workspace in
			try await PinnedClock.hold { clock in
				let before = try await rowIDs(workspace)
				let model = csvModel(workspace)
				let window = TakeoverWindow(size: CGSize(width: 1100, height: 760)) { PresentedOnce(size: .large) { CsvImportSheet(model: model) } }
				defer { window.close() }
				try await map(model, in: window)
				clock.moveOn()
				await clock.press(.return, in: window)
				try #require(await window.until { model.step == .review && model.canApply })
				await clock.pressAgain(.return, in: window)
				await window.settle(0.6)
				#expect(model.step == .review && window.center.entries.count == 1)
				#expect(try await rowIDs(workspace) == before, "nobody has read the review yet")

				clock.moveOn()
				await clock.press(.return, in: window)
				#expect(await window.until { window.center.entries.isEmpty }, "a Return of its own imports")
				#expect(try await rowIDs(workspace).count == before.count + 3)
			}
		}
	}

	@Test func aSecondReturnNeverAnswersTheNextYNABStep() async throws {
		try await withYnab { workspace, _, model in
			try await PinnedClock.hold { clock in
				let window = presentYnab(workspace)
				defer { window.close() }
				try #require(await window.until { !model.currencies.isEmpty })
				model.choose(currency: "USD")
				await model.settle()
				try #require(await window.until { model.canContinue })
				await window.settle(0.3)
				clock.moveOn()
				await clock.press(.return, in: window)
				try #require(await window.until { model.step == .accounts })
				model.setKind(.checking, for: "Checking")
				model.setKind(.savings, for: "Savings")
				await model.settle()
				try #require(await window.until { model.canContinue })
				for next in [YnabImportModel.Step.categories, .review] {
					let step = model.step
					await clock.pressAgain(.return, in: window)
					#expect(model.step == step, "nobody has read \(step) yet")
					clock.moveOn()
					await clock.press(.return, in: window)
					try #require(await window.until { model.step == next })
					try #require(await window.until { next == .review ? model.canCreate : model.canContinue })
				}
				await clock.pressAgain(.return, in: window)
				await window.settle(0.6)
				#expect(workspace.phase != .open && workspace.ynabImport != nil, "nobody has read the review yet")
			}
		}
	}

	// MARK: Helpers

	private func bankFileModel(_ workspace: WorkspaceModel) throws -> ImportTransactionsModel {
		let url = URL(filePath: #filePath).deletingLastPathComponent()
			.appending(path: "../../../../../../fixtures/synthetic/providers/ofx/checking-sgml-1252.ofx").standardizedFileURL
		return ImportTransactionsModel(
			workspace: workspace, file: try Data(contentsOf: url), fileName: "checking-sgml-1252.ofx", accountID: J.checking, accountName: "Checking", today: "2026-12-01"
		)
	}

	private func csvModel(_ workspace: WorkspaceModel) -> CsvImportModel {
		let lines = ["Date,Description,Amount", "2026-11-26,Corner Cafe,-45.50", "2026-11-27,Fernwood Market,-12.00", "2026-11-28,Payroll,2500.00"]
		return CsvImportModel(
			workspace: workspace, file: Data(lines.joined(separator: "\n").utf8), fileName: "bank.csv",
			source: .bank(accountID: J.checking, accountName: "Checking"), today: "2026-12-01"
		)
	}

	private func map(_ model: CsvImportModel, in window: TakeoverWindow) async throws {
		try #require(await window.until { model.mapper != nil }, "the sheet loads the file: \(String(describing: model.problem))")
		for (column, role) in [CsvRole.date, .payee, .amount].enumerated() { await model.setRole(role, forColumn: column) }
		await model.edit { $0.dateFormat = .yearMonthDay }
		try #require(await window.until { model.canContinueFromMapper }, "\(String(describing: model.mapper?.problems))")
		await window.settle(0.3)
	}

	private func presentYnab(_ workspace: WorkspaceModel) -> TakeoverWindow {
		TakeoverWindow(size: CGSize(width: 1100, height: 760)) {
			Color.clear.takeover(item: Binding(get: { workspace.ynabImport }, set: { workspace.ynabImport = $0 }), size: .large) { model in
				YnabImportSheet(model: model)
			}
		}
	}

	private func withYnab(_ body: (WorkspaceModel, ScratchPanels, YnabImportModel) async throws -> Void) async throws {
		let budgets = URL.temporaryDirectory.appending(path: "veritas-takeover-ynab-\(UUID().uuidString)", directoryHint: .isDirectory)
		defer { try? FileManager.default.removeItem(at: budgets) }
		let (library, panels) = RealBudgets.library(in: budgets)
		let workspace = WorkspaceModel(library: library, localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), panels: panels)
		let model = YnabImportModel(workspace: workspace, library: library, files: try TakeoverFormEditsTests.ynabFiles(), today: "2026-12-01")
		workspace.ynabImport = model
		do {
			try await body(workspace, panels, model)
		} catch {
			await workspace.closeBudget()
			throw error
		}
		await workspace.closeBudget()
	}

	private func rows(_ workspace: WorkspaceModel) async throws -> [RegisterRow] {
		let filter = RegisterFilter(search: nil, status: nil, from: nil, to: nil, categoryId: nil, payeeId: nil, uncategorized: false)
		return try #require(await workspace.report {
			try await $0.register(.account(accountId: J.checking), filter: filter, sort: RegisterSort(key: .date, ascending: false), offset: 0, limit: 100_000)
		}).rows
	}

	private func rowIDs(_ workspace: WorkspaceModel) async throws -> Set<String> {
		Set(try await rows(workspace).map(\.id))
	}
}
