import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// CSV-7.1: each category in the file starts as Leave uncategorized. A line
/// takes an existing category, or a new one in a group the user chose (D4).
struct CsvCategoriesStep: View {
	@Bindable var model: CsvImportModel

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s4) {
			if let note = model.preview?.categoriesNote {
				Text(note).accessibilityIdentifier("csv.categoriesNote")
			}
			Text(CsvWords.categoriesIntro).foregroundStyle(.textSecondary)
			HStack(spacing: Spacing.s3) {
				Button(CsvWords.acceptExactCategories) { model.acceptExactCategoryMatches() }
					.disabled(!model.hasCategoryProposals)
					.accessibilityIdentifier("csv.acceptCategories")
				Button(CsvWords.createRemaining) { model.createRemainingInImportedGroup() }
					.disabled(!model.hasRemainingCategories)
					.accessibilityIdentifier("csv.createRemaining")
				Spacer()
			}
			if let preview = model.preview {
				ForEach(preview.categories, id: \.text) { line in
					if let draft = model.categoryDrafts[line.text] {
						CategoryLineView(model: model, line: line, draft: draft)
					}
				}
			}
		}
	}
}

private struct CategoryLineView: View {
	let model: CsvImportModel
	let line: CsvCategoryLine
	let draft: CsvImportModel.CategoryDraft

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			HStack(alignment: .firstTextBaseline) {
				Text(line.text).font(.text(.body, weight: .semibold))
				Spacer()
				Text(CsvWords.categoryRows(total: line.rows, onBudget: line.onBudgetRows, offBudget: line.offBudgetRows))
					.font(.text(.caption)).foregroundStyle(.textSecondary)
					.accessibilityIdentifier("csv.category.\(line.text).counts")
			}
			Text(CsvWords.moneyTotals(moneyIn: line.moneyIn, moneyOut: line.moneyOut, format: model.format))
				.font(.text(.caption)).foregroundStyle(.textSecondary)
			Picker("Category for \(line.text)", selection: Binding(
				get: { draft.pick }, set: { model.setCategory(line.text, pick: $0) }
			)) {
				Text(CsvWords.leaveUncategorized).tag(CsvImportModel.CategoryPick.uncategorized)
				if let proposed = line.proposed {
					Text(CsvWords.exactMatch(group: proposed.groupName, category: proposed.categoryName))
						.tag(CsvImportModel.CategoryPick.existing(proposed.categoryId))
				}
				Divider()
				ForEach(model.categoryTargets, id: \.group) { target in
					Section(target.group) {
						ForEach(target.categories.filter { $0.id != line.proposed?.categoryId }, id: \.id) { category in
							Text(category.name).tag(CsvImportModel.CategoryPick.existing(category.id))
						}
					}
				}
				Divider()
				Text(CsvWords.createCategory).tag(CsvImportModel.CategoryPick.create)
			}
			.labelsHidden()
			.frame(width: 320)
			.accessibilityIdentifier("csv.category.\(line.text)")
			if draft.pick == .create { create }
		}
		.padding(Spacing.s4)
		.background(.surfaceGrouped, in: .rect(cornerRadius: Radius.section))
		.overlay { RoundedRectangle(cornerRadius: Radius.section).strokeBorder(Color.edgeGrouped) }
		.accessibilityElement(children: .contain)
		.accessibilityIdentifier("csv.category.line.\(line.text)")
	}

	private var create: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			HStack(spacing: Spacing.s3) {
				TextField(CsvWords.categoryName, text: Binding(get: { draft.name }, set: { model.setCategoryName(line.text, $0) }))
					.textFieldStyle(.roundedBorder)
					.frame(width: 220)
					.accessibilityIdentifier("csv.category.\(line.text).name")
				Picker(CsvWords.categoryGroup, selection: Binding(get: { draft.group }, set: { model.setCategoryGroup(line.text, $0) })) {
					Text(CsvWords.chooseGroup).tag(CsvImportModel.GroupPick.none)
					ForEach(model.groupTargets, id: \.id) { group in
						Text(group.isIncome ? "\(group.name) (income)" : group.name).tag(CsvImportModel.GroupPick.existing(group.id))
					}
					Divider()
					Text(CsvWords.newGroup).tag(CsvImportModel.GroupPick.new)
				}
				.frame(width: 260)
				.accessibilityIdentifier("csv.category.\(line.text).group")
			}
			if draft.group == .new {
				HStack(spacing: Spacing.s3) {
					TextField(CsvWords.newGroupName, text: Binding(get: { draft.newGroupName }, set: { model.setNewGroupName(line.text, $0) }))
						.textFieldStyle(.roundedBorder)
						.frame(width: 220)
						.accessibilityIdentifier("csv.category.\(line.text).newGroup")
					if let parent = line.parent, parent != draft.newGroupName {
						Button("Use \(parent)") { model.setNewGroupName(line.text, parent) }
					}
				}
			}
		}
	}
}
