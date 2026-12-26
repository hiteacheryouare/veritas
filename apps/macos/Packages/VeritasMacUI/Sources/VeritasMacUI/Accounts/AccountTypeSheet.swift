import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// ST-11: how Veritas counts an account, and a way to change it. A change
/// applies at once and is one undo step.
struct AccountTypeSheet: View {
	@Bindable var model: AccountTypeModel
	@Environment(\.dismissTakeover) private var dismiss

	var body: some View {
		TakeoverDialog(model.info?.name ?? "Account type") {
			content
		} footer: {
			Button("Done") { dismiss() }
				.buttonStyle(.primary)
				.keyboardShortcut(.defaultAction)
				.accessibilityIdentifier("accountType.done")
		}
		.task { await model.load() }
		.containerIdentifier("sheet.accountType")
	}

	private var content: some View {
		VStack(alignment: .leading, spacing: Spacing.s4) {
			if let info = model.info {
				Text(info.headline)
					.font(.text(.body, weight: .semibold))
					.accessibilityIdentifier("accountType.headline")
				labels(info)
				VStack(alignment: .leading, spacing: Spacing.s2) {
					Text(info.title).font(.text(.body, weight: .semibold))
					Text(info.sentence)
					Text(info.reason).foregroundStyle(.textSecondary)
					if let line = info.onBudgetLoanLine {
						Text(line).foregroundStyle(.textSecondary)
					}
					if let actual = info.actualType {
						Text("Imported type: \(actual)").foregroundStyle(.textSecondary)
					}
				}
				.fixedSize(horizontal: false, vertical: true)
				.accessibilityElement(children: .combine)
				.accessibilityIdentifier("accountType.sentence")
				if !info.movedInto.isEmpty {
					movedInto(info)
				}
				if let problem = model.problem {
					ProblemNote(text: problem)
				}
			} else if let failure = model.failure {
				LoadFailureView(failure: failure, place: .card) { await model.load() }
			} else {
				ScreenState(kind: .loading).frame(height: 240)
			}
		}
	}

	/// ST-11.4: the labels on this account's side of the budget, grouped under
	/// their type, each with its sentence (ST-11.10.1).
	private func labels(_ info: AccountTypeInfo) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			ForEach(info.choiceGroups) { group in
				Text(group.title).font(.text(.caption, weight: .semibold)).foregroundStyle(.textSecondary)
				ForEach(group.choices, id: \.code) { choice in
					LabelRow(choice: choice, isSelected: choice.code == info.label, isDisabled: model.isReadOnly) {
						Task { await model.choose(choice) }
					}
				}
			}
		}
		.containerIdentifier("accountType.picker")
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

private struct LabelRow: View {
	let choice: AccountLabelChoice
	let isSelected: Bool
	let isDisabled: Bool
	let action: () -> Void

	var body: some View {
		Button(action: action) {
			HStack(alignment: .firstTextBaseline, spacing: Spacing.s3) {
				Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
					.foregroundStyle(isSelected ? Color.textPrimary : Color.textSecondary)
				VStack(alignment: .leading, spacing: Spacing.s0) {
					Text(choice.title).font(.text(.body, weight: .semibold))
					Text(choice.sentence)
						.font(.text(.caption))
						.foregroundStyle(.textSecondary)
						.fixedSize(horizontal: false, vertical: true)
				}
				Spacer(minLength: 0)
			}
			.contentShape(.rect)
		}
		.buttonStyle(.plain)
		.disabled(isDisabled)
		.accessibilityAddTraits(isSelected ? .isSelected : [])
		.accessibilityIdentifier("accountType.label.\(choice.code)")
	}
}
