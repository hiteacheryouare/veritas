import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// The plan before anything is written: what the file adds, what it leaves
/// out and why, the rows that look like ones already here, and whether to
/// remember the mapping (CSV-6.4).
struct CsvReviewStep: View {
	@Bindable var model: CsvImportModel
	@State private var showsMore = false

	private var matched: [CsvPreviewRow] {
		model.needsChoice.filter { if case .matched = $0.row.status { true } else { false } }
	}

	private var heldBack: [CsvPreviewRow] {
		model.needsChoice.filter { entry in
			switch entry.row.status {
			case .heldBack, .interestInPayments: true
			default: false
			}
		}
	}

	private var interest: [CsvPreviewRow] { model.needsChoice.filter(\.row.asksAboutInterest) }
	private var moreInterest: [CsvPreviewRow] { model.needsChoice.filter { $0.row.interest?.figure == .banks } }

	private var payingBills: [CsvPreviewRow] {
		model.needsChoice.filter { if case .new = $0.row.status { $0.row.billOffer != nil } else { false } }
	}

	var body: some View {
		if let preview = model.preview {
			VStack(alignment: .leading, spacing: Spacing.s4) {
				VStack(alignment: .leading, spacing: Spacing.s1) {
					ForEach(CsvWords.planLines(preview.summary, format: model.format), id: \.self) { Text($0) }
				}
				.accessibilityIdentifier("csv.plan")
				if let line = model.alreadyImportedLine {
					Text(line).accessibilityIdentifier("csv.alreadyImported")
				}
				if let value = model.value {
					StatementValueRows(field: value)
				}
				if !preview.losses.isEmpty {
					VStack(alignment: .leading, spacing: Spacing.s1) {
						ForEach(preview.losses, id: \.self) { line in
							Text(line).font(.text(.caption)).foregroundStyle(.textSecondary)
						}
					}
					.fixedSize(horizontal: false, vertical: true)
					.accessibilityIdentifier("csv.losses")
				}
				ForEach(preview.warnings, id: \.self) { Text($0).foregroundStyle(.textSecondary) }
				rows(InterestWords.isThisTheInterest, interest, id: "interest", preview: preview)
				rows(CsvWords.payingBillsHeading, payingBills, id: "bills", preview: preview)
				rows(ImportWords.matchedHeading(matched.compactMap(\.row.match)), matched, id: "matched", preview: preview)
				rows(CsvWords.interestHeading, moreInterest, id: "moreInterest", preview: preview)
				rows(CsvWords.heldBackHeading, heldBack, id: "heldBack", preview: preview)
				if let balance = preview.ledgerBalance {
					Text(CsvWords.balanceOffered(balance, format: model.format)).font(.text(.caption)).foregroundStyle(.textSecondary)
				}
				Toggle(ImportWords.markCleared, isOn: $model.markCleared).accessibilityIdentifier("csv.cleared")
				remember
			}
		}
	}

	@ViewBuilder private func rows(_ title: String, _ rows: [CsvPreviewRow], id: String, preview: CsvImportPreview) -> some View {
		if !rows.isEmpty {
			VStack(alignment: .leading, spacing: Spacing.s2) {
				HStack {
					Text(title).font(.text(.body, weight: .semibold))
					Spacer()
					Text(CsvWords.rows(rows.count)).font(.figures(.body)).foregroundStyle(.textSecondary)
				}
				GroupedRows {
					ForEach(Array(rows.enumerated()), id: \.element.row.index) { position, entry in
						if position > 0 { Divider().padding(.leading, Spacing.s4) }
						ChoiceRow(model: model, entry: entry, account: accountName(entry, preview))
					}
				}
			}
			.accessibilityIdentifier("csv.group.\(id)")
		}
	}

	private func accountName(_ entry: CsvPreviewRow, _ preview: CsvImportPreview) -> String? {
		preview.accounts.indices.contains(Int(entry.account)) ? preview.accounts[Int(entry.account)].name : nil
	}

	@ViewBuilder private var remember: some View {
		if model.offersRemember {
			MoreOptions(identifier: "csv.review.more", isExpanded: $showsMore) {
				VStack(alignment: .leading, spacing: Spacing.s2) {
					Toggle(CsvWords.remember, isOn: $model.remember).accessibilityIdentifier("csv.remember")
					if model.remember {
						TextField(CsvWords.mappingNameLabel, text: $model.mappingName)
							.veritasField()
							.frame(width: 280)
							.accessibilityIdentifier("csv.mappingName")
						if let saved = model.changedSaved {
							Picker("Save", selection: $model.saveChoice) {
								Text(CsvWords.saveAsNew).tag(CsvImportModel.SaveChoice.saveAsNew)
								Text(CsvWords.updateSaved(saved.name)).tag(CsvImportModel.SaveChoice.update(saved.id))
							}
							.pickerStyle(.radioGroup)
							.labelsHidden()
							.accessibilityIdentifier("csv.saveChoice")
						}
					}
				}
			}
		}
	}
}

private struct ChoiceRow: View {
	let model: CsvImportModel
	let entry: CsvPreviewRow
	let account: String?

	private var row: ImportPreviewRow { entry.row }

	private var isMatch: Bool {
		if case .matched = row.status { true } else { row.asksAboutInterest }
	}

	private var summary: String {
		var parts = [row.payee ?? "No payee"]
		if let notes = row.notes, !notes.isEmpty { parts.append(notes) }
		if let account { parts.append(account) }
		return parts.joined(separator: ", ")
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			HStack(alignment: .firstTextBaseline, spacing: Spacing.s3) {
				if isMatch {
					Text(summary)
				} else {
					Toggle(isOn: Binding(get: { model.isIncluded(row) }, set: { model.include(row, $0) })) {
						Text(summary)
					}
					.toggleStyle(.checkbox).veritasToggle()
				}
				Spacer(minLength: Spacing.s3)
				Text(row.date).foregroundStyle(.textSecondary)
				Text(model.format.currency(row.amount)).font(.figures(.body))
			}
			InterestChoiceRows(
				row: row, title: summary, words: model.interestWords, waiting: model.waitingInterest(for: row), chosen: model.interestChoice(for: row),
				choose: { model.choose($0, for: row) }, identifier: "csv.interest.\(row.index)"
			)
			if model.action(for: row) == .add {
				BillOfferRows(row: row, answers: Binding(get: { model.bills }, set: { model.answer($0) }), format: model.format)
			}
			if case .matched(let existing, let others) = row.status {
				VStack(alignment: .leading, spacing: Spacing.s2) {
					Text(ImportWords.already(existing, others: others, format: model.format))
						.font(.text(.caption)).foregroundStyle(.textSecondary)
					Picker(ImportWords.choiceLabel(for: summary), selection: Binding(get: { model.action(for: row) }, set: { model.choose($0, for: row) })) {
						ForEach(row.allowedActions, id: \.self) { Text(label($0)).tag($0) }
					}
					.segmentedChoice()
					.accessibilityIdentifier("csv.choice.\(row.index)")
				}
			}
			if case .heldBack(let reason) = row.status {
				Text(reason == .openingBalance ? "Money moved to this same account, which is how some files write an opening balance." : "Dated before this account's starting balance.")
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
			}
		}
		.font(.text(.body))
		.padding(.horizontal, Spacing.s4)
		.padding(.vertical, Spacing.s2)
		.containerIdentifier("csv.row.\(row.index)")
	}

	private func label(_ action: ImportRowAction) -> String {
		switch action {
		case .attach: ImportWords.link(to: row.match)
		case .add: ImportWords.addAsNew
		case .skip: ImportWords.leaveOut
		case .asInterest: ImportWords.useAmount(model.format.currency(row.amount))
		}
	}
}
