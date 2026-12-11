import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// YNAB-4.2: the file doesn't say what an account is, so each one gets a type the
/// user picks. Nothing is chosen for them. "Accept suggested" sets credit cards from evidence only.
struct YnabAccountsStep: View {
	@Bindable var model: YnabImportModel

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s4) {
			HStack {
				Text(YnabWords.accountsIntro).foregroundStyle(.textSecondary)
				Spacer(minLength: Spacing.s3)
				Button(YnabWords.acceptSuggested) { model.acceptSuggested() }
					.disabled(!model.hasSuggestions)
					.accessibilityIdentifier("ynab.acceptSuggested")
			}
			if let preview = model.preview {
				ForEach(Array(preview.accounts.enumerated()), id: \.offset) { index, line in
					AccountLine(model: model, index: index, line: line)
				}
			}
		}
	}
}

private struct AccountLine: View {
	let model: YnabImportModel
	let index: Int
	let line: YnabAccountLine

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			HStack(alignment: .firstTextBaseline) {
				Text(line.name).font(.text(.body, weight: .semibold))
				Spacer()
				Text(YnabWords.accountCounts(line))
					.font(.text(.caption)).foregroundStyle(.textSecondary)
					.accessibilityIdentifier("ynab.account.\(index).counts")
			}
			Text(CsvWords.moneyTotals(moneyIn: line.moneyIn, moneyOut: line.moneyOut, format: model.format))
				.font(.text(.caption)).foregroundStyle(.textSecondary)
			ForEach(line.evidence, id: \.self) { evidence in
				if let text = YnabWords.evidence(evidence) {
					Text(text).font(.text(.caption)).foregroundStyle(.textSecondary)
						.accessibilityIdentifier("ynab.account.\(index).evidence")
				}
			}
			Picker("Type of \(line.name)", selection: Binding(get: { model.accountKinds[line.name] }, set: { model.setKind($0, for: line.name) })) {
				Text(YnabWords.chooseType).tag(NewAccountKind?.none)
				ForEach(VeritasCore.AccountGroup.allCases, id: \.self) { group in
					Section(group.title) {
						ForEach(NewAccountKind.allCases.filter { $0.group == group }, id: \.self) { kind in
							Text(kind.title).tag(Optional(kind))
						}
					}
				}
			}
			.labelsHidden()
			.frame(width: 240)
			.accessibilityIdentifier("ynab.account.\(index).type")
		}
		.padding(Spacing.s4)
		.background(.surfaceGrouped, in: .rect(cornerRadius: Radius.section))
		.overlay { RoundedRectangle(cornerRadius: Radius.section).strokeBorder(Color.edgeGrouped) }
		.accessibilityElement(children: .contain)
		.accessibilityIdentifier("ynab.account.line.\(index)")
	}
}
