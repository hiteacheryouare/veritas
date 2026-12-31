import Foundation
import VeritasCore
@testable import VeritasKit

/// A budget already made, handed over as if it had just been read from a file.
final class ReadyDraft: BudgetDraft, @unchecked Sendable {
	let session: any BudgetSession
	/// Thrown by the next saves, one each.
	@Guarded var saveErrors: [any Error] = []
	@Guarded private(set) var triedToSaveTo: [URL] = []
	@Guarded private(set) var isDiscarded = false
	/// Holds the next save until it's let go.
	@Guarded var saveGate: ImportGate?

	init(_ session: any BudgetSession) { self.session = session }

	func save(to document: URL) async throws -> any BudgetSession {
		triedToSaveTo.append(document)
		if let gate = saveGate {
			saveGate = nil
			await gate.wait()
		}
		if !saveErrors.isEmpty { throw saveErrors.removeFirst() }
		return session
	}

	func discard() async { isDiscarded = true }
}

extension BudgetLibrary {
	func importActualZip(_ zip: URL, saveAs document: URL) async throws -> any BudgetSession {
		try await saved(try await readActualZip(zip), at: document)
	}

	func createYnabBudget(name: String, request: YnabRequest, saveAs document: URL) async throws -> any BudgetSession {
		try await saved(try await readYnab(name: name, request: request), at: document)
	}

	private func saved(_ draft: any BudgetDraft, at document: URL) async throws -> any BudgetSession {
		do {
			return try await draft.save(to: document)
		} catch {
			await draft.discard()
			throw error
		}
	}
}

/// An import by someone who goes straight through: read, saved where the panel says, and opened.
extension WorkspaceModel {
	func importActualZip(_ zip: URL, skippingUpgrade: Bool = true) async {
		await startImport(ofActualZip: zip)
		await saveImport(skippingUpgrade: skippingUpgrade)
	}

	func createYnabBudget(name: String, request: YnabRequest, skippingUpgrade: Bool = true) async {
		await startImport(ofYnab: request, named: name)
		await saveImport(skippingUpgrade: skippingUpgrade)
	}

	func saveImport(skippingUpgrade: Bool = true) async {
		guard let flow = onboarding, flow.entry == .importing else { return }
		await flow.advance()
		if flow.step == .backups { await flow.skipBackupFolder() }
		if skippingUpgrade { flow.skipUpgrade() }
	}
}

/// A save panel that answers as the person would, one answer a time. `nil` is Cancel.
@MainActor
final class PickingPanels: DocumentPanels {
	private var answers: [URL?]
	private(set) var asked: [String] = []

	init(_ answers: [URL?]) { self.answers = answers }

	func saveLocation(suggesting fileName: String) async -> URL? {
		asked.append(fileName)
		return answers.isEmpty ? nil : answers.removeFirst()
	}

	func documentToOpen() async -> URL? { nil }
	func setAsideLocation(suggesting fileName: String, in folder: URL) async -> URL? { nil }
	func folderToWatch(startingAt folder: URL) async -> URL? { nil }
	func saveElsewhere(suggesting fileName: String) async -> URL? { nil }
}
