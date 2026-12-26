import Foundation
import Observation
import VeritasCore

/// File, "CSV Mappings…": the saved mappings, by name. Renaming and the options
/// that don't need the file's columns can change here; the columns' roles change in
/// the mapper, with a file open (CSV-6.5).
@MainActor
@Observable
public final class CsvMappingsModel: Identifiable {
	public private(set) var mappings: [CsvSavedMapping] = []
	public private(set) var problem: String?
	public private(set) var isLoading = false
	public private(set) var isUnreadable = false
	public var editing: CsvSavedMapping?
	public var draftName = ""
	public var draft: CsvMapping?
	public var deleting: CsvSavedMapping?
	public var confirmingDiscard = false

	@ObservationIgnored private let workspace: WorkspaceModel

	public init(workspace: WorkspaceModel) { self.workspace = workspace }

	public nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }

	public var isReadOnly: Bool { workspace.readOnly != nil }

	public func load() async {
		isLoading = true
		defer { isLoading = false }
		do {
			mappings = try await workspace.quietly { try await $0.csvSavedMappings() } ?? []
			isUnreadable = try await workspace.quietly { try await $0.csvMappingsUnreadable() } ?? false
		} catch {
			problem = message(for: error, fallback: CsvWords.mappingsNotLoaded)
		}
	}

	/// The way out of a stored value the core can't read: drop it.
	public func discardUnreadable() async {
		guard isUnreadable, !isReadOnly else { return }
		do {
			_ = try await workspace.quietly { try await $0.discardUnreadableCsvMappings() }
			problem = nil
			await load()
		} catch {
			problem = message(for: error, fallback: CsvWords.mappingNotChanged)
		}
	}

	public func startEditing(_ saved: CsvSavedMapping) {
		guard !isReadOnly else { return }
		editing = saved
		draftName = saved.name
		draft = saved.mapping
		problem = nil
	}

	public func cancelEditing() {
		editing = nil
		draft = nil
		problem = nil
	}

	public var canSave: Bool {
		guard let editing, let draft, !isReadOnly else { return false }
		let name = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
		return !name.isEmpty && (name != editing.name || draft != editing.mapping)
	}

	/// Saves the name and options, and keeps the roles as they are.
	public func save() async {
		guard canSave, let editing, let draft else { return }
		let request = CsvSaveMappingRequest(
			replaceId: editing.id, name: draftName.trimmingCharacters(in: .whitespacesAndNewlines), file: nil, mapping: draft,
			accountId: editing.accountId
		)
		do {
			_ = try await workspace.quietly { try await $0.saveCsvMapping(request) }
			cancelEditing()
			await load()
		} catch {
			problem = message(for: error, fallback: CsvWords.mappingNotChanged)
		}
	}

	public func confirmDelete(_ saved: CsvSavedMapping) async {
		deleting = nil
		guard !isReadOnly else { return }
		do {
			_ = try await workspace.quietly { try await $0.deleteCsvMapping(id: saved.id) }
			await load()
		} catch {
			problem = message(for: error, fallback: CsvWords.mappingNotChanged)
		}
	}

	private func message(for error: any Error, fallback: String) -> String {
		if case .inline(let text) = ErrorPresentation(error) { text } else { fallback }
	}
}
