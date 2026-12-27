import Foundation
import Observation

/// One working copy this Mac holds, bound to one `.veritas` file.
public struct StoredBudget: Hashable, Identifiable, Sendable {
	public let id: String
	public let name: String
	/// Where the file was last seen.
	public let documentPath: String
	/// False when the file can't be found: deleted, or on a drive that isn't connected.
	public let fileExists: Bool
	public let lastSaved: Date?
	/// The working copy's folder with its snapshots, in bytes.
	public let bytes: Int64
	/// A window has the working copy open.
	public let isOpen: Bool
	/// The working copy holds commits the file doesn't, so removing it would lose them.
	public let hasUnsavedWork: Bool

	public init(id: String, name: String, documentPath: String, fileExists: Bool, lastSaved: Date?, bytes: Int64, isOpen: Bool, hasUnsavedWork: Bool = false) {
		self.id = id
		self.name = name
		self.documentPath = documentPath
		self.fileExists = fileExists
		self.lastSaved = lastSaved
		self.bytes = bytes
		self.isOpen = isOpen
		self.hasUnsavedWork = hasUnsavedWork
	}

	public var documentURL: URL { URL(filePath: documentPath) }
}

/// Settings › Backups › Budgets on this Mac: the working copies this Mac holds, and how to remove
/// one. Removing deletes this Mac's copy and its snapshots, never the
/// `.veritas` file (D85 section 4, "Moving to another Mac").
@MainActor
@Observable
public final class StorageModel {
	public private(set) var budgets: [StoredBudget] = []
	public private(set) var hasLoaded = false
	public private(set) var problem: String?

	@ObservationIgnored private let library: any BudgetLibrary
	@ObservationIgnored private let localSettings: any LocalBudgetSettings

	public init(library: any BudgetLibrary, localSettings: any LocalBudgetSettings) {
		self.library = library
		self.localSettings = localSettings
	}

	public func load() async {
		budgets = await library.storedBudgets()
		hasLoaded = true
	}

	/// Why this copy can't be removed now, in words, or `nil`.
	public func removalBlock(_ budget: StoredBudget) -> String? {
		if budget.isOpen { return DocumentWords.stillOpen }
		if budget.hasUnsavedWork, budget.fileExists { return DocumentWords.unsavedWork(budget.name) }
		return nil
	}

	/// The file is still where it was, or the copy holds changes the file
	/// lacks, so the person is asked first.
	public func needsConfirmation(_ budget: StoredBudget) -> Bool {
		budget.fileExists || budget.hasUnsavedWork
	}

	/// What the confirmation says.
	public func confirmationMessage(_ budget: StoredBudget) -> String {
		budget.hasUnsavedWork
			? BackupWords.Storage.removeUnsavedMessage(budget.name)
			: BackupWords.Storage.removeMessage(budget.name)
	}

	public func remove(_ budget: StoredBudget) async {
		problem = nil
		do {
			try await library.removeFromThisMac(id: budget.id) { [localSettings] in localSettings.moved($0) }.forEach(localSettings.forget)
		} catch {
			problem = ErrorPresentation.coreMessage(error)
		}
		await load()
	}
}
