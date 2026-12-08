import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// CSV-9.5: each account in the file goes to an existing account, becomes a new
/// one with a type the user picks, or is left out. Nothing is chosen for the user.
struct CsvAccountsStep: View {
	@Bindable var model: CsvImportModel

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s4) {
			HStack {
				Text(CsvWords.accountsIntro).foregroundStyle(.textSecondary)
				Spacer(minLength: Spacing.s3)
				Button(CsvWords.acceptExactAccounts) { model.acceptExactAccountMatches() }
					.disabled(!model.hasAccountProposals)
					.accessibilityIdentifier("csv.acceptAccounts")
			}
			if let preview = model.preview {
				ForEach(Array(preview.accounts.enumerated()), id: \.offset) { index, line in
					if model.accountDrafts.indices.contains(index) {
						AccountLineView(model: model, index: index, line: line, draft: model.accountDrafts[index])
					}
				}
			}
		}
	}
}

private struct AccountLineView: View {
	let model: CsvImportModel
	let index: Int
	let line: CsvAccountLine
	let draft: CsvImportModel.AccountDraft

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			HStack(alignment: .firstTextBaseline) {
				Text(line.label).font(.text(.body, weight: .semibold))
				Spacer()
				Text(CsvWords.accountRows(total: line.rows, categorized: line.categorizedRows, leftOff: line.categoriesLeftOff))
					.font(.text(.caption)).foregroundStyle(.textSecondary)
					.accessibilityIdentifier("csv.account.\(index).counts")
			}
			Text(CsvWords.moneyTotals(moneyIn: line.moneyIn, moneyOut: line.moneyOut, format: model.format))
				.font(.text(.caption)).foregroundStyle(.textSecondary)
			HStack {
				Picker("Where \(line.label) goes", selection: Binding(
					get: { draft.pick }, set: { model.setAccount(index, pick: $0) }
				)) {
					Text(CsvWords.notImported).tag(CsvImportModel.AccountPick.leaveOut)
					if let proposed = line.proposed {
						Text(CsvWords.exactMatch(proposed.name)).tag(CsvImportModel.AccountPick.existing(proposed.accountId))
					}
					Divider()
					ForEach(model.openAccounts.filter { $0.id != line.proposed?.accountId }, id: \.id) { account in
						Text(account.name).tag(CsvImportModel.AccountPick.existing(account.id))
					}
					Divider()
					Text(CsvWords.createAccount).tag(CsvImportModel.AccountPick.create)
				}
				.labelsHidden()
				.frame(width: 260)
				.accessibilityIdentifier("csv.account.\(index)")
				Spacer()
			}
			if draft.pick == .create { create }
		}
		.padding(Spacing.s4)
		.background(.surfaceGrouped, in: .rect(cornerRadius: Radius.section))
		.overlay { RoundedRectangle(cornerRadius: Radius.section).strokeBorder(Color.edgeGrouped) }
		.accessibilityElement(children: .contain)
		.accessibilityIdentifier("csv.account.line.\(index)")
	}

	private var create: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			HStack(spacing: Spacing.s3) {
				TextField(CsvWords.accountName, text: Binding(get: { draft.name }, set: { model.setAccountName(index, $0) }))
					.textFieldStyle(.roundedBorder)
					.frame(width: 240)
					.accessibilityIdentifier("csv.account.\(index).name")
				Picker(CsvWords.accountType, selection: Binding(get: { draft.kind }, set: { model.setAccountKind(index, $0) })) {
					Text(CsvWords.chooseType).tag(NewAccountKind?.none)
					ForEach(VeritasCore.AccountGroup.allCases, id: \.self) { group in
						Section(group.title) {
							ForEach(NewAccountKind.allCases.filter { $0.group == group }, id: \.self) { kind in
								Text(kind.title).tag(Optional(kind))
							}
						}
					}
				}
				.frame(width: 240)
				.accessibilityIdentifier("csv.account.\(index).type")
			}
			if let note = CsvWords.leftOffIfOffBudget(line.categorizedRows) {
				Text(note).font(.text(.caption)).foregroundStyle(.textSecondary)
			}
		}
	}
}
