import Foundation
import VeritasCore

/// A budget made or read from another app's file and not saved yet: a working copy on this Mac with no `.veritas` file.
public protocol BudgetDraft: AnyObject, Sendable {
	/// To look at, and for a CSV to be imported into. What it changes is saved with the draft or goes with it.
	var session: any BudgetSession { get }
	/// Saves it to `document` and gives the session a window opens. When that
	/// fails nothing is lost, and it can be saved somewhere else.
	func save(to document: URL) async throws -> any BudgetSession
	/// Takes it away. Once it's saved it's a budget like any other, and this does nothing.
	func discard() async
}

final class CoreBudgetDraft: BudgetDraft {
	var session: any BudgetSession { core }
	private let core: CoreBudgetSession
	private let id: String
	private let library: CoreBudgetLibrary
	private let isSaved = Locked(false)

	init(_ core: CoreBudgetSession, id: String, library: CoreBudgetLibrary) {
		self.core = core
		self.id = id
		self.library = library
	}

	func save(to document: URL) async throws -> any BudgetSession {
		let session = try await library.save(core, id: id, to: document)
		isSaved.set(true)
		return session
	}

	func discard() async {
		guard !isSaved.value else { return }
		await core.close()
		library.workingCopies.remove(id: id)
	}
}
