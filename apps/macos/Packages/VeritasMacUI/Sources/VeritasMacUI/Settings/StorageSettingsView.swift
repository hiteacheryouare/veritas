import AppKit
import SwiftUI
import VeritasDesign
import VeritasKit

/// The working copies this Mac holds, one row per budget file (D85).
struct StorageSettingsView: View {
	@State private var storage: StorageModel
	@State private var removing: StoredBudget?

	init(model: WorkspaceModel) {
		_storage = State(initialValue: model.makeStorageModel())
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			SectionTitle(BackupWords.Storage.title)
			GroupedRows {
				if storage.hasLoaded, storage.budgets.isEmpty {
					Moment(BackupWords.Storage.empty, emoji: "🗄️")
						.foregroundStyle(.textSecondary)
						.frame(maxWidth: .infinity, minHeight: Size.row)
				}
				ForEach(storage.budgets) { budget in
					StoredBudgetRow(budget: budget, remove: { removing = $0 }, reveal: Self.reveal)
					if budget.id != storage.budgets.last?.id {
						Divider().padding(.leading, Spacing.s4)
					}
				}
			}
			.containerIdentifier("settings.storage")
			if let problem = storage.problem {
				ProblemNote(text: problem)
			}
		}
		.settingsTarget("storage.list")
		.padding(Spacing.s5)
		.frame(maxWidth: 640, alignment: .leading)
		.frame(maxWidth: .infinity, alignment: .leading)
		.task { await storage.load() }
		.alert(
			removing.map { BackupWords.Storage.removeTitle($0.name) } ?? "",
			isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
			presenting: removing
		) { budget in
			Button(BackupWords.Storage.removeConfirm, role: .destructive) { Task { await storage.remove(budget) } }
			Button("Cancel", role: .cancel) {}
		} message: { budget in
			Text(BackupWords.Storage.removeMessage(budget.name))
		}
	}

	private static func reveal(_ budget: StoredBudget) {
		#if DEBUG
		if StubLaunch.current != nil { return }
		#endif
		NSWorkspace.shared.activateFileViewerSelecting([budget.documentURL])
	}
}

private struct StoredBudgetRow: View {
	let budget: StoredBudget
	let remove: (StoredBudget) -> Void
	let reveal: (StoredBudget) -> Void

	var body: some View {
		HStack(alignment: .top, spacing: Spacing.s3) {
			VStack(alignment: .leading, spacing: Spacing.s1) {
				Text(budget.name)
					.font(.text(.body, weight: .semibold))
				Text(budget.fileExists ? budget.documentPath : BackupWords.Storage.notFound)
					.foregroundStyle(.textSecondary)
					.lineLimit(1)
					.truncationMode(.middle)
					.accessibilityIdentifier("settings.storage.path.\(budget.id)")
				Text(detail)
					.font(.figures(.body))
					.foregroundStyle(.textSecondary)
					.accessibilityIdentifier("settings.storage.detail.\(budget.id)")
			}
			Spacer(minLength: Spacing.s3)
			if budget.fileExists {
				Button(BackupWords.Storage.showInFinder) { reveal(budget) }
					.controlSize(.small)
					.accessibilityIdentifier("settings.storage.show.\(budget.id)")
			}
			if budget.isOpen {
				Text(BackupWords.Storage.open)
					.foregroundStyle(.textSecondary)
					.accessibilityIdentifier("settings.storage.open.\(budget.id)")
			} else {
				Button(BackupWords.Storage.remove) { remove(budget) }
					.controlSize(.small)
					.accessibilityIdentifier("settings.storage.remove.\(budget.id)")
			}
		}
		.padding(.horizontal, Spacing.s4)
		.padding(.vertical, Spacing.s3)
		.frame(minHeight: Size.row)
		.accessibilityElement(children: .contain)
		.accessibilityIdentifier("settings.storage.row.\(budget.id)")
	}

	private var detail: String {
		let saved = budget.lastSaved.map(When.text) ?? "Not saved yet"
		return "\(saved) · \(ByteCountFormatter.string(fromByteCount: budget.bytes, countStyle: .file))"
	}
}
