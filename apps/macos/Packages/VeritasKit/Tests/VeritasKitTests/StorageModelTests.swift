import Foundation
import Testing
import VeritasCore
import VeritasKit

/// D85 section 5: Settings › Backups › Budgets on this Mac lists this Mac's working copies and removes one, asking first only when its file is still there.
@MainActor
struct StorageModelTests {
	let library = OnboardingLibrary()

	private static func stored(_ id: String, exists: Bool) -> StoredBudget {
		StoredBudget(id: id, name: id.capitalized, documentPath: "/Documents/\(id).veritas", fileExists: exists, lastSaved: nil, bytes: 1_000, isOpen: false)
	}

	@Test func theListIsWhatTheLibraryHolds() async {
		library.stored = [Self.stored("home", exists: true), Self.stored("cabin", exists: false)]
		let storage = StorageModel(library: library, localSettings: InMemoryBudgetSettings())
		#expect(!storage.hasLoaded)

		await storage.load()

		#expect(storage.hasLoaded)
		#expect(storage.budgets.map(\.id) == ["home", "cabin"])
	}

	@Test func aCopyWhoseFileIsStillThereAsksFirstAndOneWhoseFileIsGoneDoesNot() {
		let storage = StorageModel(library: library, localSettings: InMemoryBudgetSettings())
		#expect(storage.needsConfirmation(Self.stored("home", exists: true)))
		#expect(!storage.needsConfirmation(Self.stored("cabin", exists: false)))
	}

	@Test func removingOneRemovesOnlyThatCopyAndReloadsTheList() async {
		let home = Self.stored("home", exists: true)
		library.stored = [home, Self.stored("cabin", exists: false)]
		let storage = StorageModel(library: library, localSettings: InMemoryBudgetSettings())
		await storage.load()

		await storage.remove(home)

		#expect(library.removed == ["home"])
		#expect(storage.budgets.map(\.id) == ["cabin"])
		#expect(storage.problem == nil)
	}

	@Test func aRefusedRemovalSaysWhyAndKeepsTheCopy() async {
		let home = Self.stored("home", exists: true)
		library.stored = [home]
		library.removalError = .Io(message: DocumentWords.stillOpen)
		let storage = StorageModel(library: library, localSettings: InMemoryBudgetSettings())
		await storage.load()

		await storage.remove(home)

		#expect(storage.budgets.map(\.id) == ["home"])
		#expect(storage.problem?.contains(DocumentWords.stillOpen) == true)
	}
}
