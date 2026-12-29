import AppKit
import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Backups to the folders you choose (R-REL-4), the budgets this Mac keeps,
/// and local snapshots (R-REL-3), whose list runs longest and so comes last.
struct BackupSettingsView<BudgetsOnThisMac: View>: View {
	let settings: BudgetSettingsModel
	@ViewBuilder let budgetsOnThisMac: BudgetsOnThisMac
	@State private var restoring: SnapshotInfo?

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			backups
			HStack {
				Button("Back Up Now", action: backUpNow)
					.disabled(settings.folderState.url == nil || settings.isBackingUp)
					.accessibilityIdentifier("settings.backUpNow")
				if settings.isBackingUp {
					ProgressView().controlSize(.small)
				}
			}
			.settingsTarget("backups.now")
			Text(BackupWords.contents)
				.font(.text(.caption))
				.foregroundStyle(.textSecondary)
				.fixedSize(horizontal: false, vertical: true)
				.accessibilityIdentifier("settings.backupContents")
			budgetsOnThisMac
				.padding(.top, Spacing.s4)
			SectionTitle("Snapshots")
				.padding(.top, Spacing.s4)
			if let retention = settings.retention {
				RetentionRows(retention: retention) { retention in
					Task { await settings.setRetention(retention) }
				}
			}
			SnapshotRows(snapshots: settings.snapshots) { restoring = $0 }
				.settingsTarget("snapshots.list")
		}
		.task { await settings.load() }
		.takeoverConfirm(
			item: $restoring,
			title: { "Restore the budget to \(When.text($0.takenAt))?" },
			message: { _ in SnapshotWords.restoreMessage }
		) { snapshot in
			ConfirmButton("Restore") { Task { await settings.restoreSnapshot(id: snapshot.id) } }
		}
	}

	private var backups: some View {
		GroupedRows {
			LabeledRow("Folder") {
				HStack(spacing: Spacing.s2) {
					Text(folderText)
						.foregroundStyle(.textSecondary)
						.lineLimit(1)
						.truncationMode(.middle)
						.accessibilityIdentifier("settings.backupFolder")
					Button("Choose…", action: chooseOwnFolder)
						.accessibilityIdentifier("settings.chooseBackupFolder")
					if settings.hasOwnFolder {
						Button("Use Default") { Task { await settings.chooseBackupFolder(nil) } }
							.accessibilityIdentifier("settings.useDefaultBackupFolder")
					}
				}
			}
			.settingsTarget("backups.folder")
			Divider().padding(.leading, Spacing.s4)
			LabeledRow("Default folder") {
				HStack(spacing: Spacing.s2) {
					Text(settings.defaultFolder.map(\.displayPath) ?? "None")
						.foregroundStyle(.textSecondary)
						.lineLimit(1)
						.truncationMode(.middle)
						.accessibilityIdentifier("settings.defaultBackupFolder")
					Button("Choose…", action: chooseDefaultFolder)
						.accessibilityIdentifier("settings.chooseDefaultBackupFolder")
				}
			}
			.settingsTarget("backups.defaultFolder")
			Divider().padding(.leading, Spacing.s4)
			LabeledRow("Schedule") {
				Picker("Schedule", selection: Binding(get: { settings.schedule }, set: settings.setSchedule)) {
					ForEach(BackupSchedule.allCases, id: \.self) { schedule in
						Text(schedule.title).tag(schedule)
					}
				}
				.labelsHidden()
				.fixedSize()
				.accessibilityIdentifier("settings.backupSchedule")
			}
			.settingsTarget("backups.schedule")
			Divider().padding(.leading, Spacing.s4)
			LabeledRow("Last backup") {
				Text(settings.backup.lastAt.map(When.text) ?? "Never")
					.font(.figures(.body))
					.foregroundStyle(.textSecondary)
					.accessibilityIdentifier("settings.lastBackup")
			}
			.settingsTarget("backups.last")
			if let problem = settings.backup.lastProblem ?? settings.backup.lastNote {
				ProblemNote(text: problem)
					.frame(maxWidth: .infinity, alignment: .leading)
					.padding(.horizontal, Spacing.s4)
					.padding(.bottom, Spacing.s3)
			}
		}
	}

	private var folderText: String {
		switch settings.folderState {
		case .folder(let folder): folder.displayPath
		case .unavailable: "Not available"
		case .none: "None"
		}
	}

	private func backUpNow() {
		Task {
			guard let problem = await settings.backUpNow() else { return }
			AccessibilityNotification.Announcement(problem).post()
		}
	}

	private func chooseOwnFolder() {
		Task {
			guard let folder = await BackupFolderPicker.choose() else { return }
			await settings.chooseBackupFolder(folder)
		}
	}

	private func chooseDefaultFolder() {
		Task {
			guard let folder = await BackupFolderPicker.choose() else { return }
			await settings.chooseDefaultBackupFolder(folder)
		}
	}
}

private struct RetentionRows: View {
	let retention: Retention
	let change: (Retention) -> Void

	var body: some View {
		GroupedRows {
			row("Hourly snapshots", \.hourly, id: "snapshots.hourly", range: 0...240)
			Divider().padding(.leading, Spacing.s4)
			row("Daily snapshots", \.daily, id: "snapshots.daily", range: 0...365)
			Divider().padding(.leading, Spacing.s4)
			row("Monthly snapshots", \.monthly, id: "snapshots.monthly", range: 0...120)
			Divider().padding(.leading, Spacing.s4)
			row("Days to keep snapshots taken before changes", \.operationDays, id: "snapshots.operationDays", range: 1...365)
		}
	}

	private func row(_ title: String, _ field: WritableKeyPath<Retention, UInt32>, id: String, range: ClosedRange<UInt32>) -> some View {
		LabeledRow(title) {
			Stepper(value: Binding(get: { retention[keyPath: field] }, set: { value in
				var updated = retention
				updated[keyPath: field] = value
				change(updated)
			}), in: range) {
				Text("\(retention[keyPath: field])")
					.font(.figures(.body))
					.frame(minWidth: 32, alignment: .trailing)
			}
		}
		.settingsTarget(id)
	}
}

private struct SnapshotRows: View {
	let snapshots: [SnapshotInfo]
	let restore: (SnapshotInfo) -> Void

	var body: some View {
		GroupedRows {
			if snapshots.isEmpty {
				Moment("No snapshots yet", emoji: "📸")
					.foregroundStyle(.textSecondary)
					.frame(maxWidth: .infinity, minHeight: Size.row)
			}
			ForEach(snapshots, id: \.id) { snapshot in
				HStack(spacing: Spacing.s3) {
					Text(When.text(snapshot.takenAt))
						.font(.figures(.body))
					Text(snapshot.reason.title)
						.foregroundStyle(.textSecondary)
					Spacer()
					Button("Restore…") { restore(snapshot) }
						.controlSize(.small)
						.accessibilityIdentifier("settings.restore.\(snapshot.id)")
				}
				.padding(.horizontal, Spacing.s4)
				.frame(minHeight: Size.row)
				.accessibilityElement(children: .contain)
				if snapshot.id != snapshots.last?.id {
					Divider().padding(.leading, Spacing.s4)
				}
			}
		}
		.containerIdentifier("settings.snapshots")
	}
}

/// Dates and times as the Mac formats them.
enum When {
	static func text(_ date: Date) -> String {
		date.formatted(date: .abbreviated, time: .shortened)
	}

	static func text(_ coreMoment: String) -> String {
		(try? Date(coreMoment, strategy: .iso8601)).map(text) ?? coreMoment
	}
}

private extension URL {
	var displayPath: String {
		let path = path(percentEncoded: false)
		return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
	}
}
