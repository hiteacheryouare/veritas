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
	@Environment(\.dismissTakeover) private var dismiss

	var body: some View {
		TakeoverDialog(model.title) {
			content
		} footer: {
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
			Button("Save") { save() }
				.buttonStyle(.primary)
				.keyboardShortcut(.defaultAction)
				.accessibilityIdentifier("updateValue.save")
		}
		.onChange(of: model.amount.text) { model.amountChanged() }
		.task { await model.refreshPreview() }
		.tracksUnsavedEdits([model.date, model.amount.text, model.note])
		.containerIdentifier("sheet.updateValue")
	}

	private var content: some View {
		VStack(alignment: .leading, spacing: Spacing.s4) {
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
		}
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
					figure("Transfers in minus transfers out", model.format.currency(preview.moved), id: "moved")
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
	@Environment(\.dismissTakeover) private var dismiss

	var body: some View {
		TakeoverDialog("Value history") {
			VStack(alignment: .leading, spacing: Spacing.s4) {
				GroupedRows {
					LabeledRow("Update every") {
						CadencePicker(model: model)
					}
				}
				if model.values.isEmpty {
					Text("No values yet.")
						.foregroundStyle(.textSecondary)
				} else {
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
				if let problem = model.problem {
					ProblemNote(text: problem)
				}
			}
		} footer: {
			Button("Done") { dismiss() }
				.buttonStyle(.primary)
				.keyboardShortcut(.defaultAction)
		}
		.containerIdentifier("sheet.valueHistory")
	}
}

private struct ValueHistoryRow: View {
	let value: AssetValue
	let format: MoneyFormat

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s0) {
			HStack(spacing: Spacing.s3) {
				Text(RegisterRow.full(value.date))
					.lineLimit(1)
					.frame(minWidth: 110, alignment: .leading)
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
					.lineLimit(1)
					.frame(minWidth: 120, alignment: .trailing)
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
		.formPicker()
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
			.foregroundStyle(Color.tone(.warning, .ink))
			.accessibilityIdentifier("value.badge")
	}
}

/// "Update values": every account past its update date in one sheet (VAL-12.4).
struct UpdateAllValuesSheet: View {
	let model: UpdateAllValuesModel
	@State private var opening = OpeningPress()
	@Environment(\.dismissTakeover) private var dismiss

	var body: some View {
		TakeoverDialog("Update values") {
			VStack(alignment: .leading, spacing: Spacing.s4) {
				if !model.rows.isEmpty {
					section(model.rates.isEmpty ? nil : InterestWords.todaysValues) {
						ForEach(model.rows) { UpdateAllValuesRow(row: $0, last: model.lastLine($0)) }
					}
				}
				if !model.rates.isEmpty {
					section(InterestWords.loanRates) {
						ForEach(model.rates) { RateCheckRow(row: $0, words: model.words) }
					}
				}
				if let problem = model.problem {
					ProblemNote(text: problem).accessibilityIdentifier("updateValues.problem")
				}
			}
		} footer: {
			Button("Cancel", role: .cancel) { dismiss() }
				.buttonStyle(.secondary)
			Button("Save") {
				guard !opening.isStillArriving() else { return }
				Task { if await model.save() { dismiss() } }
			}
			.buttonStyle(.primary)
			.keyboardShortcut(.defaultAction)
			.accessibilityIdentifier("updateValues.save")
		}
		.motion(.settle, value: model.rateWarnings)
		.onChange(of: model.rateWarnings) { old, warnings in
			let new = warnings.filter { !old.contains($0) }
			guard !new.isEmpty else { return }
			opening.shownAgain()
			AccessibilityNotification.Announcement(new.joined(separator: " ")).post()
		}
		.task { if !model.hasLoaded { await model.load() } }
		.tracksUnsavedEdits(model.rows.map(\.field.text) + model.rates.map { "\($0.text) \($0.isSame) \($0.stopsAsking)" }, isReady: model.hasLoaded)
		.containerIdentifier("sheet.updateValues")
	}

	private func section(_ title: String?, @ViewBuilder rows: () -> some View) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			if let title { SectionTitle(title) }
			GroupedRows { Divided(content: rows) }
		}
	}
}

private struct UpdateAllValuesRow: View {
	let row: UpdateAllValuesModel.Row
	let last: String?

	var body: some View {
		HStack(spacing: Spacing.s3) {
			VStack(alignment: .leading, spacing: Spacing.s0) {
				Text(row.status.accountName).font(.text(.body, weight: .medium))
				if let last {
					Text(last)
						.font(.text(.caption))
						.foregroundStyle(.textSecondary)
				}
			}
			Spacer()
			AmountTextField(field: row.field, takesFocus: false, label: "\(row.status.accountName), value today") { _ in }
				.frame(width: 130)
		}
		.padding(.horizontal, Spacing.s4)
		.padding(.vertical, Spacing.s2)
		.accessibilityElement(children: .contain)
		.accessibilityIdentifier("updateValues.row.\(row.status.accountId)")
	}
}

/// A loan's rate to check: the same as before, a new one, or don't ask again.
private struct RateCheckRow: View {
	@Bindable var row: UpdateAllValuesModel.RateRow
	let words: InterestWords
	@FocusState private var isFocused: Bool

	private var caption: String? { row.stopsAsking ? InterestWords.wontAsk : row.check.lastChecked.map(words.lastChecked) }

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			fields
			if let warning = row.rateWarning(words) {
				WarningLine(warning)
					.accessibilityIdentifier("updateValues.rateWarning.\(row.id)")
					.revealsInDialog("updateValues.rateWarning.\(row.id)")
			}
		}
		.padding(.horizontal, Spacing.s4)
		.padding(.vertical, Spacing.s2)
		.accessibilityElement(children: .contain)
		.accessibilityIdentifier("updateValues.row.\(row.id)")
	}

	private var fields: some View {
		HStack(spacing: Spacing.s3) {
			VStack(alignment: .leading, spacing: Spacing.s0) {
				Text(row.name).font(.text(.body, weight: .medium))
				if let caption {
					Text(caption)
						.font(.text(.caption))
						.foregroundStyle(.textSecondary)
				}
			}
			Spacer()
			Group {
				if let rate = row.check.rateE8 {
					Toggle(words.still(rate), isOn: $row.isSame)
						.toggleStyle(.checkbox).veritasToggle()
						.accessibilityIdentifier("updateValues.still.\(row.id)")
				}
				RateField(title: InterestWords.newRate, text: $row.text, prompt: InterestWords.newRate, identifier: "updateValues.rate.\(row.id)", isFocused: $isFocused)
					.foregroundStyle(row.isSame ? Color.textTertiary : Color.textPrimary)
			}
			.disabled(row.stopsAsking)
			MoreMenu("More for \(row.name)", identifier: "updateValues.more.\(row.id)") {
				Button(row.stopsAsking ? InterestWords.keepAsking : InterestWords.dontAskAgain) { row.stopsAsking.toggle() }
			}
			.labelStyle(.iconOnly)
		}
	}
}

extension View {
	/// VAL-3.4: Delete asks first, with the opening-value prompt or the VAL-2.7 line.
	func confirmsValueDeletion(_ pending: Binding<(value: AssetValue, words: AssetValueDelete)?>, format: MoneyFormat, delete: @escaping (AssetValue) -> Void) -> some View {
		takeoverConfirm(
			item: Binding(get: { pending.wrappedValue }, set: { pending.wrappedValue = $0 }),
			title: { "Delete the value on \(RegisterRow.full($0.value.date))?" },
			message: { found in
				let words = [found.words.prompt, found.words.effect].compactMap(\.self)
				return words.isEmpty ? nil : words.joined(separator: " ")
			}
		) { found in
			ConfirmButton("Delete Value", role: .destructive) { delete(found.value) }
		}
	}
}
