import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// Another app's CSV with no budget open, against the real core: the whole import happens before anything is saved.
@MainActor
struct CsvDraftTests {
	enum Stop: CaseIterable { case mapper, accounts, categories, review, pairs, save }

	private static let csv = Data("""
	Date,Merchant,Category,Account,Original Statement,Notes,Amount,Tags,Owner,Id
	2026-08-01,Harbor Marina,Boat fuel,Everyday Checking,HARBOR,,-40.00,,Sam,m-1
	2026-08-03,To savings,,Everyday Checking,XFER,,-200.00,,Sam,m-2
	2026-08-04,From checking,,Rainy Day,XFER,,200.00,,Sam,m-3
	2026-08-05,Lakeside Roofing,,Cabin,ROOF,,-900.00,,Sam,m-4

	""".utf8)
	private static let kinds: [String: NewAccountKind] = ["Everyday Checking": .checking, "Rainy Day": .savings, "Cabin": .property]

	@MainActor private struct Place {
		let library: CoreBudgetLibrary
		let panels: ScratchPanels

		func leftBehind() -> [String] {
			let copies = try? FileManager.default.contentsOfDirectory(at: library.workingCopies.root, includingPropertiesForKeys: [.isDirectoryKey])
				.filter { try $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true }
			let documents = try? FileManager.default.contentsOfDirectory(atPath: panels.folder.path(percentEncoded: false))
			return (copies ?? []).map(\.lastPathComponent) + (documents ?? [])
		}
	}

	private func withEmptyWindow(_ body: (WorkspaceModel, Place) async throws -> Void) async throws {
		let scratch = URL.temporaryDirectory.appending(path: "veritas-csv-draft-\(UUID().uuidString)", directoryHint: .isDirectory)
		defer { try? FileManager.default.removeItem(at: scratch) }
		let (library, panels) = RealBudget.library(in: scratch)
		let workspace = WorkspaceModel(library: library, format: MoneyFormat(), panels: panels, preferences: InMemoryDefaults())
		do {
			try await body(workspace, Place(library: library, panels: panels))
		} catch {
			await workspace.closeWindow()
			throw error
		}
		await workspace.closeWindow()
	}

	/// Answers the sheet up to `stop`, as the person would.
	private func walk(_ workspace: WorkspaceModel, to stop: Stop) async throws -> CsvImportModel {
		workspace.reviewAppCsv(Self.csv, named: "Monarch export.csv")
		await eventually { workspace.csvImport != nil }
		let model = try #require(workspace.csvImport, "\(String(describing: workspace.alert))")
		#expect(workspace.phase == .empty && workspace.overview == nil, "nothing is open while the sheet is")
		await model.load()
		guard stop != .mapper else { return model }
		await model.continueFromMapper()
		try #require(model.step == .accounts, "\(String(describing: model.problem))")
		guard stop != .accounts else { return model }
		for (index, account) in try #require(model.preview).accounts.enumerated() {
			model.setAccount(index, pick: .create)
			model.setAccountKind(index, Self.kinds[account.name])
		}
		await model.settle()
		model.next()
		try #require(model.step == .categories)
		guard stop != .categories else { return model }
		model.createRemainingInImportedGroup()
		await model.settle()
		model.next()
		try #require(model.step == .review)
		guard stop != .review else { return model }
		#expect(await model.apply(), "\(String(describing: model.problem))")
		try #require(model.step == .pairs && model.pairs.count == 1)
		if stop == .save { model.finish() }
		return model
	}

	private func closeSheet(_ workspace: WorkspaceModel) {
		workspace.csvImport = nil
		workspace.csvSheetDismissed()
	}

	private func saveStep(_ workspace: WorkspaceModel) async throws -> OnboardingFlow {
		await eventually { workspace.onboarding?.canContinue == true }
		let flow = try #require(workspace.onboarding)
		try #require(flow.step == .save)
		return flow
	}

	@Test(arguments: Stop.allCases) func leavingAtAnyStepLeavesNothingBehind(at stop: Stop) async throws {
		try await withEmptyWindow { workspace, place in
			_ = try await walk(workspace, to: stop)
			#expect(place.leftBehind().count == 1, "only the copy the import works on")
			closeSheet(workspace)
			if stop == .pairs || stop == .save {
				let flow = try await saveStep(workspace)
				#expect(place.library.workingCopies.all().isEmpty, "bound to no file")
				flow.close()
			}
			await eventually { workspace.csvDraft == nil && workspace.onboarding == nil && place.leftBehind().isEmpty }
			#expect(place.leftBehind().isEmpty && workspace.csvDraft == nil)
			#expect(workspace.phase == .empty && workspace.onboarding == nil && workspace.alert == nil)
			#expect(place.panels.asked.isEmpty && workspace.recents.entries.isEmpty)
			#expect(workspace.canStartBudgetFromAppCsv, "the first screen takes another file")
		}
	}

	/// A budget double-clicked in Finder waits for the import, which still reaches the save step.
	@Test(arguments: [true, false]) func aBudgetOpenedMeanwhileWaitsForTheImport(saving: Bool) async throws {
		try await withEmptyWindow { workspace, place in
			try FileManager.default.createDirectory(at: place.panels.folder, withIntermediateDirectories: true)
			let other = place.panels.folder.appending(path: "Other.veritas")
			let budget = NewBudget(name: "Other", currencyCode: "USD", numberStyle: .commaDot, accounts: [], hasRetirementPlan: false, hasHealthSavingsAccount: false)
			await (try await place.library.createBudget(budget, saveAs: other)).close()

			_ = try await walk(workspace, to: .pairs)
			await workspace.openDocument(other)
			#expect(workspace.phase == .empty && workspace.csvImport != nil, "the sheet stays")
			closeSheet(workspace)
			let flow = try await saveStep(workspace)
			if saving {
				await flow.advance()
				#expect(place.panels.asked == ["Monarch export.veritas"] && workspace.overview?.document.lastPathComponent == "Monarch export.veritas")
				await flow.skipBackupFolder()
			} else {
				flow.close()
			}
			await eventually { workspace.isOpen(other) && workspace.phase == .open }
			#expect(workspace.isOpen(other) && workspace.csvDraft == nil && workspace.alert == nil)
		}
	}

	@Test func aBudgetOpenedMeanwhileOpensOnceTheSheetIsGivenUp() async throws {
		try await withEmptyWindow { workspace, place in
			_ = try await walk(workspace, to: .mapper)
			let missing = place.panels.folder.appending(path: "Gone.veritas")
			await workspace.openDocument(missing)
			#expect(workspace.alert == nil, "not looked for yet")
			closeSheet(workspace)
			await eventually { workspace.alert != nil }
			#expect(workspace.csvDraft == nil && workspace.phase == .empty)
		}
	}

	@Test func closingTheWindowLeavesNothingBehind() async throws {
		try await withEmptyWindow { workspace, place in
			_ = try await walk(workspace, to: .review)
			await workspace.closeWindow()
			#expect(place.leftBehind().isEmpty && workspace.csvDraft == nil && workspace.csvImport == nil)
		}
	}

	/// The accounts, the transfer and the remembered columns are in the file itself, so they're there when it's opened again.
	@Test func whatTheSheetDidIsInTheSavedBudget() async throws {
		try await withEmptyWindow { workspace, place in
			let model = try await walk(workspace, to: .pairs)
			model.togglePair(try #require(model.pairs.first))
			await model.makeSelectedTransfers()
			#expect(model.isFinished && model.problem == nil)
			closeSheet(workspace)
			let flow = try await saveStep(workspace)
			#expect(flow.budgetName == "Monarch export" && flow.accountCount == 3)
			#expect(flow.previewSheet?.groups.contains { $0.name == CsvWords.importedGroup } == true, "the preview shows the budget as it will open")
			await flow.advance()
			#expect(flow.step == .backups)
			await flow.skipBackupFolder()
			#expect(workspace.onboarding == nil && workspace.phase == .open && workspace.csvDraft == nil, "there's nothing to set up")
			#expect(workspace.ynabPairs == nil && workspace.upgrade == nil && !workspace.isImportFollowUpPending)
			let document = try #require(workspace.overview?.document)
			#expect(document.lastPathComponent == "Monarch export.veritas" && place.panels.asked == ["Monarch export.veritas"])

			for reopened in [false, true] {
				if reopened {
					await workspace.closeBudget()
					await workspace.openDocument(document)
				}
				let accounts = try #require(workspace.overview?.accounts)
				#expect(Set(accounts.map(\.name)) == Set(Self.kinds.keys))
				let checking = try #require(accounts.first { $0.name == "Everyday Checking" }?.id)
				let savings = try #require(accounts.first { $0.name == "Rainy Day" }?.id)
				let rows = try await RealCoreAccountsTests.allRows(workspace, .account(accountId: checking))
				#expect(rows.first { $0.amount == -20_000 }?.transferAccountId == savings)
				let saved = try #require(try await workspace.quietly { try await $0.csvSavedMappings() })
				#expect(saved.map(\.name) == [model.mappingName])
			}
		}
	}

	/// VAL-8.4 asks about accounts that have a stated value, and one the file makes has none yet.
	@Test func anAccountTheFileMakesIsNeverAskedAboutItsValue() async throws {
		try await withEmptyWindow { workspace, _ in
			let model = try await walk(workspace, to: .pairs)
			let desk = try #require(workspace.csvDraft?.desk)
			#expect(desk.overview?.accounts.first { $0.name == "Cabin" }?.balance == -90_000)
			#expect(desk.valuesBelowZero.isEmpty && desk.alert == nil && model.problem == nil)
			#expect(!model.roles.contains { CsvWords.valueRoles.contains($0) })
		}
	}

	@Test func aYnabRegisterGoesToTheYnabImportInstead() async throws {
		try await withEmptyWindow { workspace, place in
			let model = try await walk(workspace, to: .mapper)
			model.importFromYnabInstead()
			#expect(workspace.csvImport == nil && !workspace.isYnabPickerShown, "the picker waits for the sheet to be gone")
			workspace.csvSheetDismissed()
			#expect(workspace.isYnabPickerShown)
			await eventually { place.leftBehind().isEmpty }
			#expect(place.leftBehind().isEmpty && workspace.csvDraft == nil)
		}
	}
}
