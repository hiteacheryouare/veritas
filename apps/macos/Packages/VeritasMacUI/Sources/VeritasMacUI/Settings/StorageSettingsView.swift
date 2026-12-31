import AppKit
import SwiftUI
import VeritasDesign
import VeritasKit

/// Settings › Backups › Budgets on this Mac: the working copies this Mac holds, one row per budget file (D85).
struct StorageSettingsView: View {
	private let model: WorkspaceModel
	@State private var storage: StorageModel
	@State private var removing: StoredBudget?

	init(model: WorkspaceModel) {
		self.model = model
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
					StoredBudgetRow(budget: budget, block: storage.removalBlock(budget), remove: remove, reveal: Self.reveal)
					if budget.id != storage.budgets.last?.id {
						Divider().padding(.leading, Spacing.s4)
					}
				}
			}
			.containerIdentifier("settings.storage")
			if let problem = storage.problem {
				ProblemNote(text: problem)
			}
			watchFolder
		}
		.settingsTarget("backups.budgets")
		.task { await storage.load() }
		.takeoverConfirm(
			item: $removing,
			title: { BackupWords.Storage.removeTitle($0.name) },
			message: { storage.confirmationMessage($0) },
			cancelTakesReturn: true
		) { budget in
			ConfirmButton(BackupWords.Storage.removeConfirm, role: .destructive) { Task { await storage.remove(budget) } }
		}
	}

	@ViewBuilder private var watchFolder: some View {
		if model.canWatchFolder || model.watchedFolderName != nil {
			GroupedRows {
				CaptionedRow(
					BackupWords.Storage.watchTitle,
					caption: model.watchedFolderName.map(BackupWords.Storage.watching) ?? BackupWords.Storage.watchDetail
				) {
					if model.canWatchFolder {
						Button(BackupWords.Storage.watchChoose) { Task { await model.chooseFolderToWatch() } }
							.controlSize(.small)
							.accessibilityIdentifier("settings.watchFolder.choose")
					}
				}
				.padding(.vertical, Spacing.s2)
			}
			.settingsTarget("backups.watchFolder")
		}
	}

	private func remove(_ budget: StoredBudget) {
		if storage.needsConfirmation(budget) {
			removing = budget
		} else {
			Task { await storage.remove(budget) }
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
	let block: String?
	let remove: (StoredBudget) -> Void
	let reveal: (StoredBudget) -> Void

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s1) {
			HStack(alignment: .top, spacing: Spacing.s2) {
				VStack(alignment: .leading, spacing: Spacing.s1) {
					Text(budget.name)
						.font(.text(.body, weight: .semibold))
					Text(budget.fileExists ? budget.documentPath : BackupWords.Storage.notFound)
						.foregroundStyle(.textSecondary)
						.lineLimit(1)
						.truncationMode(.middle)
						.accessibilityIdentifier("settings.storage.path.\(budget.id)")
				}
				Spacer(minLength: Spacing.s2)
				if budget.fileExists {
					Button(BackupWords.Storage.showInFinder) { reveal(budget) }
						.controlSize(.small)
						.accessibilityIdentifier("settings.storage.show.\(budget.id)")
				}
				Button(BackupWords.Storage.remove) { remove(budget) }
					.controlSize(.small)
					.disabled(block != nil)
					.accessibilityIdentifier("settings.storage.remove.\(budget.id)")
			}
			Text(detail)
				.font(.figures(.body))
				.foregroundStyle(.textSecondary)
				.accessibilityIdentifier("settings.storage.detail.\(budget.id)")
			if let block {
				Text(block)
					.foregroundStyle(.textSecondary)
					.fixedSize(horizontal: false, vertical: true)
					.accessibilityIdentifier("settings.storage.block.\(budget.id)")
			}
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.padding(.horizontal, Spacing.s4)
		.padding(.vertical, Spacing.s3)
		.frame(minHeight: Size.row)
		.containerIdentifier("settings.storage.row.\(budget.id)")
	}

	private var detail: String {
		let saved = budget.lastSaved.map(When.text) ?? "Not saved yet"
		return "\(saved) · \(ByteCountFormatter.string(fromByteCount: budget.bytes, countStyle: .file))"
	}
}
