import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// YNAB-5: the income question, the income names, card payment categories and the
/// categories to hide. Each choice is recounted by the core, and a name clash blocks.
struct YnabCategoriesStep: View {
	@Bindable var model: YnabImportModel

	var body: some View {
		if let preview = model.preview {
			VStack(alignment: .leading, spacing: Spacing.s4) {
				ForEach(Array(preview.blockers.enumerated()), id: \.offset) { _, blocker in
					if case .names = blocker, let text = YnabWords.blocker(blocker) {
						VStack(alignment: .leading, spacing: Spacing.s1) {
							Text(YnabWords.namesHeading).font(.text(.body, weight: .semibold))
							Text(text)
						}
						.accessibilityIdentifier("ynab.blocker.names")
					}
				}
				if let question = preview.incomeQuestion { income(question) }
				names(preview)
				payments
				inactive
				created(preview)
			}
		}
	}

	private func income(_ question: YnabIncomeQuestion) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			Text(YnabWords.incomeQuestion).font(.text(.body, weight: .semibold))
			Picker(YnabWords.incomeQuestion, selection: Binding(get: { model.income }, set: { model.answerIncome($0) })) {
				Text(YnabWords.chooseIncome).tag(YnabIncomeAnswer.unanswered)
				ForEach(question.candidates, id: \.self) { source in
					Text(YnabWords.source(source)).tag(YnabIncomeAnswer.pick(source: source))
				}
				Divider()
				Text(YnabWords.incomeNone).tag(YnabIncomeAnswer.noneOfThese)
			}
			.labelsHidden()
			.frame(width: 320)
			.accessibilityIdentifier("ynab.income")
			Text(YnabWords.incomeNote).font(.text(.caption)).foregroundStyle(.textSecondary)
		}
		.accessibilityElement(children: .contain)
		.accessibilityIdentifier("ynab.incomeQuestion")
	}

	private func names(_ preview: YnabPreview) -> some View {
		GroupedRows {
			LabeledRow(YnabWords.incomeGroupLabel) {
				TextField(YnabWords.incomeGroupLabel, text: Binding(get: { model.incomeGroupName }, set: model.setIncomeGroupName))
					.textFieldStyle(.roundedBorder)
					.labelsHidden()
					.frame(width: 260)
					.accessibilityIdentifier("ynab.incomeGroup")
			}
			if preview.incomeCategory != nil, preview.pickedIncome == nil {
				Divider().padding(.leading, Spacing.s4)
				LabeledRow(YnabWords.incomeCategoryLabel) {
					TextField(YnabWords.incomeCategoryLabel, text: Binding(get: { model.incomeCategoryName }, set: model.setIncomeCategoryName))
						.textFieldStyle(.roundedBorder)
						.labelsHidden()
						.frame(width: 260)
						.accessibilityIdentifier("ynab.incomeCategory")
				}
			}
		}
	}

	@ViewBuilder private var payments: some View {
		let lines = model.paymentLines
		if !lines.isEmpty {
			VStack(alignment: .leading, spacing: Spacing.s2) {
				Text(YnabWords.paymentHeading).font(.text(.body, weight: .semibold))
				Text(YnabWords.paymentIntro).font(.text(.caption)).foregroundStyle(.textSecondary)
				GroupedRows {
					ForEach(Array(lines.enumerated()), id: \.offset) { position, line in
						if position > 0 { Divider().padding(.leading, Spacing.s4) }
						VStack(alignment: .leading, spacing: Spacing.s1) {
							Toggle(isOn: Binding(get: { model.leavesOut(line) }, set: { model.setLeavesOut(line, $0) })) {
								Text("\(YnabWords.paymentLeaveOut) \(YnabWords.source(line.source))")
							}
							.toggleStyle(.checkbox)
							.accessibilityIdentifier("ynab.payment.\(position)")
							if line.groupIsPayments {
								Text(YnabWords.paymentGroupText).font(.text(.caption)).foregroundStyle(.textSecondary)
							}
						}
						.padding(.horizontal, Spacing.s4)
						.padding(.vertical, Spacing.s2)
					}
				}
			}
			.accessibilityIdentifier("ynab.payments")
		}
	}

	@ViewBuilder private var inactive: some View {
		let lines = model.inactiveLines
		if !lines.isEmpty {
			VStack(alignment: .leading, spacing: Spacing.s2) {
				Text(YnabWords.hideHeading).font(.text(.body, weight: .semibold))
				Text(YnabWords.hideIntro).font(.text(.caption)).foregroundStyle(.textSecondary)
				GroupedRows {
					ForEach(Array(lines.enumerated()), id: \.offset) { position, line in
						if position > 0 { Divider().padding(.leading, Spacing.s4) }
						Toggle(isOn: Binding(get: { model.hidden.contains(line.source) }, set: { model.setHidden(line.source, $0) })) {
							Text("\(YnabWords.hide) \(YnabWords.source(line.source))")
						}
						.toggleStyle(.checkbox)
						.padding(.horizontal, Spacing.s4)
						.padding(.vertical, Spacing.s2)
						.accessibilityIdentifier("ynab.hide.\(position)")
					}
				}
			}
			.accessibilityIdentifier("ynab.inactive")
		}
	}

	private func created(_ preview: YnabPreview) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			Text(YnabWords.createdHeading).font(.text(.body, weight: .semibold))
			GroupedRows {
				createdRow(name: preview.incomeGroup, categories: preview.incomeCategories)
					.accessibilityIdentifier("ynab.created.income")
				ForEach(Array(preview.groups.enumerated()), id: \.offset) { _, group in
					Divider().padding(.leading, Spacing.s4)
					createdRow(name: group.name, categories: group.categories)
				}
			}
		}
		.accessibilityIdentifier("ynab.created")
	}

	private func createdRow(name: String, categories: [String]) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s1) {
			Text(name).font(.text(.body, weight: .semibold))
			Text(categories.joined(separator: ", ")).font(.text(.caption)).foregroundStyle(.textSecondary)
		}
		.padding(.horizontal, Spacing.s4)
		.padding(.vertical, Spacing.s2)
		.frame(maxWidth: .infinity, alignment: .leading)
	}
}
