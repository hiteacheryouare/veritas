import AppKit
import SwiftUI
import UniformTypeIdentifiers
import VeritasCore
import VeritasDesign
import VeritasKit

/// "Update value: {account}" (VAL-12.4): a date, the value, and the core's
/// VAL-8.3 lines and VAL-2.7 effect line before anything is saved.
struct UpdateValueSheet: View {
	@Bindable var model: AssetValueEditorModel
	/// Present when editing a saved value, so it can be deleted from here.
	let delete: (() -> Void)?
	@State private var showsDetail = false
	@Environment(\.dismiss) private var dismiss

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s4) {
			Text(model.title)
				.font(.text(.title, weight: .semibold))
				.accessibilityIdentifier("updateValue.title")
			GroupedRows {
				LabeledRow("Date") {
					DatePicker("Date", selection: $model.date, in: ...model.latestDate, displayedComponents: .date)
						.veritasDatePicker()
						.labelsHidden()
						.accessibilityIdentifier("updateValue.date")
				}
				Divider()
				LabeledRow("Value") {
					AmountTextField(field: model.amount) { exit in
						if exit == .done { save() }
						if exit == .cancel { dismiss() }
					}
					.frame(width: 140)
					.accessibilityIdentifier("updateValue.amount")
				}
				Divider()
				LabeledRow("Note") {
					TextField("Note", text: $model.note)
						.labelsHidden()
						.textFieldStyle(.plain)
						.multilineTextAlignment(.trailing)
						.frame(width: 220)
						.accessibilityIdentifier("updateValue.note")
				}
			}
			if let line = model.statementLine {
				Text(line)
					.foregroundStyle(.textSecondary)
					.accessibilityIdentifier("updateValue.statement")
			}
			if let line = model.statement?.shortLine {
				Text(line).foregroundStyle(.textSecondary)
			}
			if let preview = model.preview {
				pieces(preview)
			}
			if let problem = model.problem {
				ProblemNote(text: problem).accessibilityIdentifier("updateValue.problem")
			}
			HStack {
				if let delete {
					Button("Delete Value…", role: .destructive) { delete() }
						.buttonStyle(.destructive)
						.accessibilityIdentifier("updateValue.delete")
				} else {
					Button("From Statement…") { Task { await chooseStatement() } }
						.buttonStyle(.secondary)
						.help("Read the value from an OFX or QFX investment statement")
						.accessibilityIdentifier("updateValue.fromStatement")
				}
				Spacer()
				Button("Cancel", role: .cancel) { dismiss() }
					.buttonStyle(.secondary)
					.keyboardShortcut(.cancelAction)
				Button("Save") { save() }
					.buttonStyle(.primary)
					.keyboardShortcut(.defaultAction)
					.accessibilityIdentifier("updateValue.save")
			}
		}
		.padding(Spacing.s5)
		.frame(width: 480)
		.onChange(of: model.amount.text) { model.amountChanged() }
		.task { await model.refreshPreview() }
		.containerIdentifier("sheet.updateValue")
	}

	private func save() {
		Task { if await model.save() { dismiss() } }
	}

	/// VAL-10.1: the value and its date fill the fields for review.
	private func chooseStatement() async {
		let panel = NSOpenPanel()
		panel.allowedContentTypes = ["ofx", "qfx"].compactMap { UTType(filenameExtension: $0) }
		panel.allowsMultipleSelection = false
		panel.canChooseDirectories = false
		panel.prompt = "Read Value"
		guard await panel.beginOnKeyWindow() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) else { return }
		await model.useStatement(data)
	}

	@ViewBuilder private func pieces(_ preview: AssetValuePreview) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			GroupedRows {
				figure("Balance before this update", model.format.currency(preview.balanceBefore), id: "before")
				Divider()
				figure("New value", model.format.currency(preview.value), id: "value")
				Divider()
				figure(preview.opening ? "Starting balance" : "Change in value", preview.opening ? model.format.currency(preview.change) : model.format.signedCurrency(preview.change), id: "change")
			}
			DisclosureGroup("Details", isExpanded: $showsDetail) {
				VStack(alignment: .leading, spacing: Spacing.s1) {
					figure("Money moved in or out", model.format.currency(preview.moved), id: "moved")
					if preview.other != 0 {
						figure("Other entries", model.format.currency(preview.other), id: "other")
					}
				}
				.padding(.top, Spacing.s1)
			}
			.font(.text(.caption))
			.accessibilityIdentifier("updateValue.details")
			if let old = preview.replaces {
				Text("Replaces \(model.format.currency(old)) on this date.")
					.foregroundStyle(.textSecondary)
					.accessibilityIdentifier("updateValue.replaces")
			}
			if let effect = preview.effect {
				Text(effect)
					.foregroundStyle(.textSecondary)
					.accessibilityIdentifier("updateValue.effect")
			}
		}
	}

	private func figure(_ title: String, _ value: String, id: String) -> some View {
		HStack {
			Text(title).foregroundStyle(.textSecondary)
			Spacer()
			Text(value).font(.figures(.body, weight: .semibold))
		}
		.padding(.horizontal, Spacing.s4)
		.frame(minHeight: 28)
		.accessibilityElement(children: .combine)
		.accessibilityIdentifier("updateValue.\(id)")
	}
}

/// An account's stated values, newest first, and how often it asks for one (VAL-6, VAL-12.1).
struct ValueHistorySheet: View {
	let model: AssetValuesModel
	let edit: (AssetValue) -> Void
	let delete: (AssetValue) -> Void
	@Environment(\.dismiss) private var dismiss

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s4) {
			Text("Value history").font(.text(.title, weight: .semibold))
			GroupedRows {
				LabeledRow("Update every") {
					CadencePicker(model: model)
				}
			}
			if model.values.isEmpty {
				Text("No values yet.")
					.foregroundStyle(.textSecondary)
			} else {
				ScrollView {
					GroupedRows {
						ForEach(Array(model.values.reversed().enumerated()), id: \.element.id) { index, value in
							if index > 0 { Divider().padding(.leading, Spacing.s4) }
							ValueHistoryRow(value: value, format: model.format)
								.contextMenu {
									Button("Edit Value…") { edit(value) }
									Button("Delete Value…", role: .destructive) { delete(value) }
								}
								.disabled(model.isReadOnly)
						}
					}
				}
				.frame(maxHeight: 360)
			}
			if let problem = model.problem {
				ProblemNote(text: problem)
			}
			HStack {
				Spacer()
				Button("Done") { dismiss() }
					.buttonStyle(.primary)
					.keyboardShortcut(.defaultAction)
			}
		}
		.padding(Spacing.s5)
		.frame(width: 520)
		.containerIdentifier("sheet.valueHistory")
	}
}

private struct ValueHistoryRow: View {
	let value: AssetValue
	let format: MoneyFormat

	var body: some View {
		VStack(alignment: .leading, spacing: 2) {
			HStack(spacing: Spacing.s3) {
				Text(RegisterRow.full(value.date))
					.frame(width: 110, alignment: .leading)
				Text(value.opening ? "Starting balance" : value.source.title)
					.foregroundStyle(.textSecondary)
				Spacer()
				if !value.opening {
					Text(format.signedCurrency(value.change))
						.font(.figures(.body))
						.foregroundStyle(.textSecondary)
				}
				Text(format.currency(value.value))
					.font(.figures(.body, weight: .semibold))
					.frame(width: 120, alignment: .trailing)
			}
			if let line = value.reviewLine {
				Text(line)
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
			}
			if let note = value.note {
				Text(note)
					.font(.text(.caption))
					.foregroundStyle(.textTertiary)
			}
		}
		.padding(.horizontal, Spacing.s4)
		.padding(.vertical, Spacing.s2)
		.accessibilityElement(children: .combine)
		.accessibilityIdentifier("valueHistory.\(value.date)")
	}
}

struct CadencePicker: View {
	let model: AssetValuesModel

	var body: some View {
		Picker("Update every", selection: Binding(
			get: { model.status?.cadence ?? .off },
			set: { cadence in Task { await model.setCadence(cadence) } }
		)) {
			ForEach(ValueCadence.choices, id: \.self) { Text($0.title).tag($0) }
		}
		.labelsHidden()
		.frame(width: 140)
		.disabled(model.isReadOnly)
		.accessibilityIdentifier("valueHistory.cadence")
	}
}

/// "Last updated {Mon d}" on an account past its update date (VAL-12.4).
struct ValueBadge: View {
	let text: String

	var body: some View {
		Text(text)
			.font(.text(.caption, weight: .medium))
			.foregroundStyle(.textSecondary)
			.padding(.horizontal, Spacing.s2)
			.padding(.vertical, 2)
			.background(Color.surfaceRaised, in: .capsule)
			.overlay { Capsule().strokeBorder(Color.edgeControl) }
			.accessibilityIdentifier("value.badge")
	}
}

/// "Update values": every account past its update date in one sheet (VAL-12.4).
struct UpdateAllValuesSheet: View {
	let model: UpdateAllValuesModel
	@Environment(\.dismiss) private var dismiss

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s4) {
			Text("Update values").font(.text(.title, weight: .semibold))
			GroupedRows {
				ForEach(Array(model.rows.enumerated()), id: \.element.id) { index, row in
					if index > 0 { Divider().padding(.leading, Spacing.s4) }
					UpdateAllValuesRow(row: row, last: model.lastLine(row))
				}
			}
			if let problem = model.problem {
				ProblemNote(text: problem).accessibilityIdentifier("updateValues.problem")
			}
			HStack {
				Spacer()
				Button("Cancel", role: .cancel) { dismiss() }
					.buttonStyle(.secondary)
					.keyboardShortcut(.cancelAction)
				Button("Save") { Task { if await model.save() { dismiss() } } }
					.buttonStyle(.primary)
					.keyboardShortcut(.defaultAction)
					.accessibilityIdentifier("updateValues.save")
			}
		}
		.padding(Spacing.s5)
		.frame(width: 560)
		.task { if !model.hasLoaded { await model.load() } }
		.containerIdentifier("sheet.updateValues")
	}
}

private struct UpdateAllValuesRow: View {
	@Bindable var row: UpdateAllValuesModel.Row
	let last: String?

	var body: some View {
		HStack(spacing: Spacing.s3) {
			VStack(alignment: .leading, spacing: 2) {
				Text(row.status.accountName).font(.text(.body, weight: .medium))
				if let last {
					Text(last)
						.font(.text(.caption))
						.foregroundStyle(.textSecondary)
				}
			}
			Spacer()
			AmountTextField(field: row.field, takesFocus: false) { _ in }
				.frame(width: 130)
				.disabled(row.skipped)
				.accessibilityLabel("Value today")
			Toggle("Skip", isOn: $row.skipped)
				.toggleStyle(.checkbox)
				.accessibilityIdentifier("updateValues.skip.\(row.status.accountId)")
		}
		.padding(.horizontal, Spacing.s4)
		.padding(.vertical, Spacing.s2)
		.accessibilityElement(children: .contain)
		.accessibilityIdentifier("updateValues.row.\(row.status.accountId)")
	}
}

extension View {
	/// VAL-3.4: Delete asks first, with the opening-value prompt or the VAL-2.7 line.
	func confirmsValueDeletion(_ pending: Binding<(value: AssetValue, words: AssetValueDelete)?>, format: MoneyFormat, delete: @escaping (AssetValue) -> Void) -> some View {
		confirmationDialog(
			pending.wrappedValue.map { "Delete the value on \(RegisterRow.full($0.value.date))?" } ?? "",
			isPresented: Binding(get: { pending.wrappedValue != nil }, set: { if !$0 { pending.wrappedValue = nil } }),
			presenting: pending.wrappedValue
		) { found in
			Button("Delete Value", role: .destructive) { delete(found.value) }
			Button("Cancel", role: .cancel) {}
		} message: { found in
			let words = [found.words.prompt, found.words.effect].compactMap(\.self)
			if !words.isEmpty {
				Text(words.joined(separator: " "))
			}
		}
	}
}
