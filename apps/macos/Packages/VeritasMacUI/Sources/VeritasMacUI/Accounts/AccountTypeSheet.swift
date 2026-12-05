import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// ST-11: how Veritas counts an account, and a way to change it. A change
/// applies at once and is one undo step.
struct AccountTypeSheet: View {
	@Bindable var model: AccountTypeModel
	@Environment(\.dismiss) private var dismiss

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s4) {
			if let info = model.info {
				Text(info.name).font(.text(.title, weight: .semibold))
				GroupedRows {
					LabeledRow("Type") {
						Picker("Type", selection: Binding(get: { info.accountType }, set: { type in Task { await model.choose(type) } })) {
							ForEach(info.choices, id: \.self) { type in Text(type.title).tag(type) }
						}
						.labelsHidden()
						.pickerStyle(.segmented)
						.fixedSize()
						.disabled(model.isReadOnly)
						.accessibilityIdentifier("accountType.picker")
					}
				}
				if model.canKeepCurrent {
					Button("Keep as \(info.accountType.title)") { Task { await model.choose(info.accountType) } }
						.disabled(model.isReadOnly)
						.accessibilityIdentifier("accountType.keep")
				}
				VStack(alignment: .leading, spacing: Spacing.s2) {
					Text(info.sentence)
					Text(info.reason).foregroundStyle(.textSecondary)
					if let line = info.onBudgetLoanLine {
						Text(line).foregroundStyle(.textSecondary)
					}
					if let actual = info.actualType {
						Text("Actual's account type: \(actual)").foregroundStyle(.textSecondary)
					}
				}
				.fixedSize(horizontal: false, vertical: true)
				.accessibilityIdentifier("accountType.sentence")
				if !info.movedInto.isEmpty {
					movedInto(info)
				}
				if let problem = model.problem {
					ProblemNote(text: problem)
				}
			} else {
				ProgressView().frame(maxWidth: .infinity)
			}
			HStack {
				Spacer()
				Button("Done") { dismiss() }
					.buttonStyle(.borderedProminent)
					.keyboardShortcut(.defaultAction)
					.accessibilityIdentifier("accountType.done")
			}
		}
		.padding(Spacing.s5)
		.frame(width: 480)
		.task { await model.load() }
		.containerIdentifier("sheet.accountType")
	}

	private func movedInto(_ info: AccountTypeInfo) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			Text("Moved into it, last 12 months").font(.text(.body, weight: .semibold))
			GroupedRows {
				ForEach(Array(info.movedInto.enumerated()), id: \.element.label) { index, line in
					if index > 0 { Divider().padding(.leading, Spacing.s4) }
					LabeledRow(line.label) {
						Text(model.format.currency(line.amount)).font(.figures(.body))
					}
				}
			}
		}
	}
}
