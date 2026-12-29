import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// Another budget's file takes a budget's name while that budget has changes
/// no file holds. Close Budget says opening the name brings it back, so it does.
@MainActor
struct ReplacedFileTests {
	enum Arrival: CaseIterable { case moved, copied }

	private let scratch: URL
	private let library: CoreBudgetLibrary
	private let panels: ScratchPanels
	private let settings = InMemoryBudgetSettings()

	init() throws {
		let made = URL.temporaryDirectory.appending(path: "veritas-replaced-\(UUID().uuidString)", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
		let real = try #require(realpath(made.path(percentEncoded: false), nil))
		defer { free(real) }
		scratch = URL(filePath: String(cString: real), directoryHint: .isDirectory)
		library = CoreBudgetLibrary(workingCopies: scratch.appending(path: "Budgets", directoryHint: .isDirectory), device: "Test Mac")
		panels = ScratchPanels(folder: scratch)
	}

	private func cleanUp() { try? FileManager.default.removeItem(at: scratch) }

	private func document(_ name: String) -> URL { scratch.appending(path: "\(name).veritas") }

	private func make(_ name: String, on library: CoreBudgetLibrary? = nil) async throws {
		let budget = NewBudget(
			name: name, currencyCode: "USD", numberStyle: .commaDot,
			accounts: [StartingAccount(name: "\(name) checking", type: .checking, balance: 5_000)],
			hasRetirementPlan: false, hasHealthSavingsAccount: false
		)
		await (try await (library ?? self.library).createBudget(budget, saveAs: document(name))).close()
	}

	private func window(on name: String) async -> WorkspaceModel {
		let model = WorkspaceModel(library: library, localSettings: settings, format: MoneyFormat(), panels: panels, bridgeRoot: nil)
		await model.openDocument(document(name))
		return model
	}

	private func add(_ account: String, to model: WorkspaceModel) async throws {
		_ = try await #require(model.session).createAccount(NewAccount(name: account, kind: .checking, startingBalance: 0), loan: nil)
	}

	private func accounts(in model: WorkspaceModel) async throws -> [String] {
		try await #require(model.session).accounts().accounts.map(\.name)
	}

	private func binding(of name: String) throws -> DocumentBinding {
		try #require(library.workingCopies.all().first { $0.documentURL == document(name) })
	}

	/// Closed with a change its file doesn't have, as when its drive was full.
	private func leaveUnsaved(_ account: String, in name: String) async throws {
		let files = FaultyFiles()
		let failing = CoreBudgetLibrary(workingCopies: library.workingCopies.root, files: files, device: "Test Mac")
		let session = try await failing.open(document: document(name))
		files.beforeSwap = { throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError) }
		_ = try await session.createAccount(NewAccount(name: account, kind: .checking, startingBalance: 0), loan: nil)
		await session.close()
		try #require(try binding(of: name).hasUnsavedWork)
	}

	@Test(arguments: Arrival.allCases, [false, true])
	func openingItsNameBringsBackTheBudgetWithUnsavedChanges(arrival: Arrival, bothUnsaved: Bool) async throws {
		defer { cleanUp() }
		try await make("Household")
		try await make("Cabin")
		for name in ["Household", "Cabin"] {
			let model = await window(on: name)
			settings.setPins([.goal(id: name)], for: try #require(model.overview?.document))
			await model.closeBudget()
		}
		if bothUnsaved { try await leaveUnsaved("Boat fund", in: "Cabin") }
		let cabin = try binding(of: "Cabin")
		let theirs = try Data(contentsOf: document("Cabin"))
		let household = await window(on: "Household")
		try await add("Rainy day", to: household)
		try FileManager.default.removeItem(at: document("Household"))
		switch arrival {
		case .moved: try FileManager.default.moveItem(at: document("Cabin"), to: document("Household"))
		case .copied: try FileManager.default.copyItem(at: document("Cabin"), to: document("Household"))
		}
		_ = await (household.session as? CoreBudgetSession)?.saveDocument()
		await household.refresh()
		#expect(household.trouble?.notice == .replaced(name: "Household"))
		await household.closeBudget()

		let again = await window(on: "Household")
		#expect(again.trouble?.notice == .replaced(name: "Household") && again.conflict == nil && again.pendingCopy == nil && again.readOnly == nil)
		#expect(try await accounts(in: again).contains("Rainy day"))
		#expect(again.pins == [.goal(id: "Household")])
		let known = try #require(library.workingCopies.binding(id: cabin.id))
		#expect(known.lastGeneration == cabin.lastGeneration && known.lineage == cabin.lineage && known.hasUnsavedWork == bothUnsaved && known.stopped == nil, "the other budget is left as it was")
		if arrival == .copied {
			let other = await window(on: "Cabin")
			#expect(other.trouble == nil && other.conflict == nil)
			#expect(try await accounts(in: other).contains("Boat fund") == bothUnsaved && other.pins == [.goal(id: "Cabin")])
			await other.closeBudget()
		}
		panels.savesElsewhereAt = document("Household, kept")
		await again.saveElsewhere()
		#expect(again.alert == nil && again.trouble == nil)
		await again.closeBudget()
		#expect(try Data(contentsOf: document("Household")) == theirs)

		let after = await window(on: "Household")
		switch arrival {
		case .moved:
			#expect(after.trouble == nil && after.conflict == nil && after.pendingCopy == nil && after.readOnly == nil)
			#expect(try await accounts(in: after) == ["Cabin checking"] + (bothUnsaved ? ["Boat fund"] : []) && after.pins == [.goal(id: "Cabin")])
			await after.closeBudget()
			#expect(try !#require(library.workingCopies.binding(id: cabin.id)).hasUnsavedWork)
		case .copied:
			#expect(after.pendingCopy != nil && after.session == nil, "now it asks about the copy")
		}
		let kept = await window(on: "Household, kept")
		#expect(try await accounts(in: kept) == ["Household checking", "Rainy day"] && kept.pins == [.goal(id: "Household")])
		await kept.closeBudget()
	}

	@Test(arguments: Arrival.allCases)
	func aBudgetWithNothingUnsavedNeverHoldsItsNameBack(arrival: Arrival) async throws {
		defer { cleanUp() }
		try await make("Household")
		try await make("Cabin")
		try FileManager.default.removeItem(at: document("Household"))
		switch arrival {
		case .moved: try FileManager.default.moveItem(at: document("Cabin"), to: document("Household"))
		case .copied: try FileManager.default.copyItem(at: document("Cabin"), to: document("Household"))
		}
		let opened = await window(on: "Household")
		#expect(opened.trouble == nil && opened.conflict == nil)
		switch arrival {
		case .moved: #expect(try await accounts(in: opened) == ["Cabin checking"])
		case .copied: #expect(opened.pendingCopy != nil)
		}
		await opened.closeBudget()
	}

	/// Each file still holds its own budget, so each opens under the name it has now.
	@Test(arguments: [false, true])
	func swappingTwoBudgetsNamesLosesNeithersChanges(bothUnsaved: Bool) async throws {
		defer { cleanUp() }
		try await make("Household")
		try await make("Cabin")
		if bothUnsaved { try await leaveUnsaved("Boat fund", in: "Cabin") }
		let household = await window(on: "Household")
		try await add("Rainy day", to: household)
		try FileManager.default.moveItem(at: document("Household"), to: document("Swap"))
		try FileManager.default.moveItem(at: document("Cabin"), to: document("Household"))
		try FileManager.default.moveItem(at: document("Swap"), to: document("Cabin"))
		_ = await (household.session as? CoreBudgetSession)?.saveDocument()
		await household.closeBudget()
		for (name, expected) in [("Household", ["Cabin checking"] + (bothUnsaved ? ["Boat fund"] : [])), ("Cabin", ["Household checking", "Rainy day"])] {
			let again = await window(on: name)
			#expect(again.trouble == nil && again.conflict == nil && again.readOnly == nil)
			#expect(try await accounts(in: again) == expected)
			await again.closeBudget()
		}
		#expect(library.workingCopies.all().allSatisfy { !$0.hasUnsavedWork })
	}

	@Test func aNewBudgetUnderTheOldNameOfAnOpenOneOpensAsItself() async throws {
		defer { cleanUp() }
		let otherMac = CoreBudgetLibrary(workingCopies: scratch.appending(path: "Other Mac", directoryHint: .isDirectory), device: "Other Mac")
		try await make("Household")
		try await make("Cabin", on: otherMac)
		let household = await window(on: "Household")
		try await add("Rainy day", to: household)
		try FileManager.default.moveItem(at: document("Household"), to: document("Household 2026"))
		try FileManager.default.moveItem(at: document("Cabin"), to: document("Household"))

		let cabin = await window(on: "Household")
		#expect(cabin.readOnly == nil && cabin.trouble == nil && cabin.conflict == nil)
		#expect(try await accounts(in: cabin) == ["Cabin checking"])
		await cabin.closeBudget()
		await household.closeBudget()
		let again = await window(on: "Household 2026")
		#expect(try await accounts(in: again) == ["Household checking", "Rainy day"])
		await again.closeBudget()
	}
}
