import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// File, "CSV Mappings…": the saved mappings by name, with rename, a few
/// options and delete. Deleting a mapping touches no transaction (CSV-6.5).
struct CsvMappingsSheet: View {
	@Bindable var model: CsvMappingsModel
	@Environment(\.dismissTakeover) private var dismiss

	var body: some View {
		TakeoverDialog(CsvWords.mappingsTitle) {
			VStack(alignment: .leading, spacing: Spacing.s3) {
				if let problem = model.problem { ProblemNote(text: problem) }
				if model.isReadOnly { Text(CsvWords.mappingsReadOnly).foregroundStyle(.textSecondary) }
				if model.isUnreadable {
					HStack {
						Text(CsvWords.mappingsUnreadable)
						Spacer()
						Button(CsvWords.discardUnreadable) { model.confirmingDiscard = true }
							.buttonStyle(.destructive)
							.disabled(model.isReadOnly)
							.accessibilityIdentifier("csvMappings.discard")
					}
				}
				if model.mappings.isEmpty && !model.isLoading {
					Text(CsvWords.noMappings).foregroundStyle(.textSecondary)
				}
				ForEach(model.mappings, id: \.id) { saved in
					if model.editing?.id == saved.id { editor(saved) } else { row(saved) }
				}
			}
		} footer: {
			Button(CsvWords.done) { dismiss() }
				.buttonStyle(.primary)
				.keyboardShortcut(.defaultAction)
				.accessibilityIdentifier("csvMappings.done")
		}
		.task { await model.load() }
		.takeoverConfirm(
			item: Binding(get: { model.deleting }, set: { model.deleting = $0 }),
			title: { CsvWords.deleteQuestion($0.name) },
			message: { _ in CsvWords.deleteDetail },
			cancelTitle: CsvWords.cancelButton,
			cancelTakesReturn: true
		) { saved in
			ConfirmButton(CsvWords.delete, role: .destructive) { Task { await model.confirmDelete(saved) } }
				.accessibilityIdentifier("csvMappings.delete.confirm")
		}
		.takeoverConfirm(CsvWords.discardQuestion, isPresented: $model.confirmingDiscard, message: CsvWords.discardDetail, cancelTitle: CsvWords.cancelButton, cancelTakesReturn: true) {
			ConfirmButton(CsvWords.discardUnreadable, role: .destructive) { Task { await model.discardUnreadable() } }
		}
		.containerIdentifier("sheet.csvMappings")
	}

	private func row(_ saved: CsvSavedMapping) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s1) {
			HStack {
				Text(saved.name).font(.text(.body, weight: .semibold))
				Spacer()
				Button(CsvWords.rename) { model.startEditing(saved) }
					.buttonStyle(.ghost)
					.disabled(model.isReadOnly)
					.accessibilityIdentifier("csvMappings.edit.\(saved.name)")
				Button(CsvWords.delete) { model.deleting = saved }
					.buttonStyle(.ghost)
					.disabled(model.isReadOnly)
					.accessibilityIdentifier("csvMappings.delete.\(saved.name)")
			}
			Text(([CsvWords.columns(saved.columnCount)] + saved.summary).joined(separator: ", "))
				.font(.text(.caption)).foregroundStyle(.textSecondary)
		}
		.padding(Spacing.s4)
		.cardSurface()
	}

	@ViewBuilder private func editor(_ saved: CsvSavedMapping) -> some View {
		if let draft = model.draft {
			VStack(alignment: .leading, spacing: Spacing.s3) {
				TextField(CsvWords.mappingNameLabel, text: $model.draftName)
					.veritasField()
					.accessibilityIdentifier("csvMappings.name")
				Picker(CsvWords.dateFormatQuestion, selection: Binding(get: { draft.dateFormat }, set: { model.draft?.dateFormat = $0 })) {
					Text("Not set").tag(CsvDateFormat?.none)
					ForEach([CsvDateFormat.yearMonthDay, .monthDayYear, .dayMonthYear], id: \.self) { Text(CsvWords.title($0)).tag(Optional($0)) }
				}
				.accessibilityIdentifier("csvMappings.dateFormat")
				Picker(CsvWords.decimalMark, selection: Binding(get: { draft.decimalMark }, set: { model.draft?.decimalMark = $0 })) {
					ForEach([CsvDecimalMark.automatic, .point, .comma], id: \.self) { Text(CsvWords.title($0)).tag($0) }
				}
				Picker(CsvWords.tagSeparator, selection: Binding(get: { draft.tagSeparator }, set: { model.draft?.tagSeparator = $0 })) {
					ForEach([CsvTagSeparator.comma, .semicolon, .pipe, .space, .whole], id: \.self) { Text(CsvWords.title($0)).tag($0) }
				}
				if draft.hasSingleAmount {
					Toggle(CsvWords.reverseSigns, isOn: Binding(get: { draft.reverseSigns }, set: { model.draft?.reverseSigns = $0 }))
					.toggleStyle(.checkbox).veritasToggle()
				}
				HStack {
					Spacer()
					Button(CsvWords.cancelButton) { model.cancelEditing() }
						.buttonStyle(.ghost)
					Button("Save") { Task { await model.save() } }
						.buttonStyle(.ghost)
						.disabled(!model.canSave)
						.accessibilityIdentifier("csvMappings.save")
				}
			}
			.padding(Spacing.s4)
			.cardSurface()
			.tracksUnsavedEdits([model.draftName, draft.dateFormat, draft.decimalMark, draft.tagSeparator, draft.reverseSigns])
		}
	}
}
