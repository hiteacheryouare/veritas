import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// File, "Import Transactions…": the plan for one statement of a bank file,
/// reviewed before anything is written.
struct ImportTransactionsSheet: View {
	static let size = TakeoverSize.medium
	@Bindable var model: ImportTransactionsModel
	@State private var press = OpeningPress()
	@Environment(\.dismissTakeover) private var dismiss

	var body: some View {
		TakeoverDialog(ImportWords.title) {
			VStack(alignment: .leading, spacing: Spacing.s4) {
				Text(ImportWords.intoAccount(file: model.fileName, account: model.accountName))
					.foregroundStyle(.textSecondary)
				if model.preview != nil {
					Text(ImportWords.summary(adding: model.addCount, linking: model.linkCount, interest: model.interestCount, matchedLeftOut: model.matchedLeftOutCount))
						.fixedSize(horizontal: false, vertical: true)
						.accessibilityIdentifier("import.summary")
				}
				content
				Toggle(ImportWords.markCleared, isOn: $model.markCleared)
					.toggleStyle(.checkbox).veritasToggle()
					.accessibilityIdentifier("import.cleared")
			}
		} footer: {
			footer
		}
		.task { await model.load() }
		.onChange(of: model.preview, initial: true) { if $1 != nil { press.shownAgain() } }
		.tracksUnsavedEdits([model.picked, model.bills, model.markCleared, model.confirmedCurrency, model.statement, model.dateOrder], isReady: model.preview != nil)
		.containerIdentifier("sheet.import")
	}

	@ViewBuilder private var content: some View {
		if let problem = model.problem {
			ProblemNote(text: problem)
				.accessibilityIdentifier("import.problem")
				.revealsInDialog("import.problem")
		}
		if let preview = model.preview {
			ForEach(preview.warnings, id: \.self) { Text($0).foregroundStyle(.textSecondary) }
			choosers(preview)
			if let mismatch = preview.currencyMismatch {
				VStack(alignment: .leading, spacing: Spacing.s2) {
					Text(ImportWords.currencyMismatch(file: mismatch.file, budget: mismatch.budget))
					Toggle(ImportWords.currencyConfirm, isOn: $model.confirmedCurrency)
						.toggleStyle(.checkbox).veritasToggle()
						.accessibilityIdentifier("import.currency")
				}
			}
			if let value = model.value {
				StatementValueRows(field: value)
			}
			ForEach(model.groups) { group in
				GroupView(model: model, group: group)
			}
			if let line = model.alreadyImportedLine {
				Text(line).accessibilityIdentifier("import.alreadyImported")
			} else {
				if model.groups.isEmpty && model.problem == nil && model.value == nil {
					Text(ImportWords.nothingNew).foregroundStyle(.textSecondary)
				}
				if model.alreadyImportedCount > 0 {
					Text(ImportWords.alreadyImported(model.alreadyImportedCount)).foregroundStyle(.textSecondary)
				}
			}
			if !preview.losses.isEmpty {
				VStack(alignment: .leading, spacing: Spacing.s1) {
					ForEach(preview.losses, id: \.self) { line in
						Text(line).font(.text(.caption)).foregroundStyle(.textSecondary)
					}
				}
				.fixedSize(horizontal: false, vertical: true)
				.accessibilityIdentifier("import.losses")
			}
			if let balance = preview.ledgerBalance {
				Text(balanceLine(balance)).font(.text(.caption)).foregroundStyle(.textSecondary)
			}
		} else if model.isLoading {
			ScreenState(kind: .loading).frame(height: 240)
		}
	}

	@ViewBuilder private func choosers(_ preview: ImportPreview) -> some View {
		if preview.statements.count > 1 {
			Picker("Statement", selection: Binding(get: { preview.statement }, set: { index in Task { await model.chooseStatement(index) } })) {
				ForEach(preview.statements, id: \.index) { statement in
					Text("\(statement.label), \(statement.rows) rows").tag(statement.index)
				}
			}
			.accessibilityIdentifier("import.statement")
		}
		if preview.dateOrderAssumed != nil {
			VStack(alignment: .leading, spacing: Spacing.s2) {
				Text(ImportWords.chooseDateOrder)
				Picker("Dates", selection: Binding(get: { model.dateOrder ?? .monthFirst }, set: { order in Task { await model.chooseDateOrder(order) } })) {
					Text("Month first, 03/04 is March 4").tag(ImportDateOrder.monthFirst)
					Text("Day first, 03/04 is 3 April").tag(ImportDateOrder.dayFirst)
				}
				.pickerStyle(.radioGroup)
				.labelsHidden()
				.accessibilityIdentifier("import.dateOrder")
			}
		}
	}

	private func balanceLine(_ balance: ImportLedgerBalance) -> String {
		let amount = model.format.currency(balance.amount)
		return balance.asOf.map { "The file's balance is \(amount) on \($0)." } ?? "The file's balance is \(amount)."
	}

	@ViewBuilder private var footer: some View {
		Spacer()
		Button("Cancel") { dismiss() }
			.buttonStyle(.secondary)
			.accessibilityIdentifier("import.cancel")
		Button(ImportWords.importButton(adding: model.addCount, linking: model.linkCount)) {
			guard !press.isStillArriving() else { return }
			Task {
				if await model.apply() { return dismiss() }
				press.shownAgain()
				if let problem = model.problem { AccessibilityNotification.Announcement(problem).post() }
			}
		}
		.buttonStyle(.primary)
		.keyboardShortcut(.defaultAction)
		.disabled(!model.canApply)
		.accessibilityIdentifier("import.apply")
	}
}

private struct GroupView: View {
	let model: ImportTransactionsModel
	let group: ImportTransactionsModel.Group

	private var title: String {
		switch group.kind {
		case .interest: InterestWords.isThisTheInterest
		case .new: "New"
		case .matched: "These look like transactions you entered"
		case .heldBack: "Not selected"
		}
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			HStack {
				Text(title).font(.text(.body, weight: .semibold))
				Spacer()
				Text(ImportWords.rows(group.rows.count)).font(.figures(.body)).foregroundStyle(.textSecondary)
			}
			GroupedRows {
				ForEach(Array(group.rows.enumerated()), id: \.element.index) { position, row in
					if position > 0 { Divider().padding(.leading, Spacing.s4) }
					RowView(model: model, row: row)
				}
			}
		}
		.containerIdentifier("import.group.\(group.id)")
	}
}

private struct RowView: View {
	@Bindable var model: ImportTransactionsModel
	let row: ImportPreviewRow

	private var isMatch: Bool {
		if case .matched = row.status { true } else { row.asksAboutInterest }
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			HStack(alignment: .firstTextBaseline, spacing: Spacing.s3) {
				if !isMatch {
					Toggle(isOn: Binding(get: { model.isIncluded(row) }, set: { _ in model.toggle(row) })) {
						Text(summary)
					}
					.toggleStyle(.checkbox).veritasToggle()
					.accessibilityLabel(spoken)
				} else {
					Text(summary)
						.accessibilityLabel(spoken)
				}
				Spacer(minLength: Spacing.s3)
				Text(row.date).foregroundStyle(.textSecondary).fixedSize().accessibilityHidden(true)
				Text(model.format.currency(row.amount)).font(.figures(.body)).fixedSize().accessibilityHidden(true)
			}
			InterestChoiceRows(
				row: row, title: summary, words: model.interestWords, waiting: model.waitingInterest(for: row), chosen: model.interestChoice(for: row),
				choose: { model.choose($0, for: row) }, identifier: "import.interest.\(row.index)"
			)
			if model.action(for: row) == .add {
				BillOfferRows(row: row, answers: $model.bills, format: model.format)
			}
			if case .matched(let existing, let others) = row.status {
				VStack(alignment: .leading, spacing: Spacing.s2) {
					Text(yours(existing, others: others)).font(.text(.caption)).foregroundStyle(.textSecondary)
					Picker(ImportWords.choiceLabel(for: summary), selection: Binding(get: { model.action(for: row) }, set: { model.choose($0, for: row) })) {
						ForEach(row.allowedActions, id: \.self) { Text(label($0)).tag($0) }
					}
					.segmentedChoice()
					.accessibilityIdentifier("import.choice.\(row.index)")
				}
			}
			if case .heldBack(let reason) = row.status {
				Text(reason == .openingBalance ? "Money moved to this same account, which is how QIF writes an opening balance." : "Dated before this account's starting balance.")
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
			}
		}
		.font(.text(.body))
		.padding(.horizontal, Spacing.s4)
		.padding(.vertical, Spacing.s2)
		.containerIdentifier("import.row.\(row.index)")
	}

	private var summary: String {
		let payee = row.payee ?? "No payee"
		guard let notes = row.notes, !notes.isEmpty else { return payee }
		return "\(payee), \(notes)"
	}

	private var spoken: String {
		"\(summary), \(row.date), \(model.format.currency(row.amount))"
	}

	private func yours(_ existing: ImportExistingRow, others: UInt32) -> String {
		var line = "Yours: \(existing.date), \(model.format.currency(existing.amount))"
		if let payee = existing.payee { line += ", \(payee)" }
		if let notes = existing.notes, !notes.isEmpty { line += ", \(notes)" }
		if existing.reconciled { line += ". It's reconciled, so linking changes nothing else about it." }
		if others > 0 { line += others == 1 ? " 1 other also fits." : " \(others) others also fit." }
		return line
	}

	private func label(_ action: ImportRowAction) -> String {
		switch action {
		case .attach: ImportWords.link
		case .add: ImportWords.addAsNew
		case .skip: ImportWords.leaveOut
		case .asInterest: ImportWords.useAmount(model.format.currency(row.amount))
		}
	}
}
