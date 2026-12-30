import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// One When row: field, op and value. The rules editor and a bill's extra
/// settings both use it.
struct RuleConditionRow: View {
	@Binding var editing: RuleEditing
	let index: Int
	let context: any RuleValueContext
	let amounts: AmountSlots
	let fields: [RuleField]
	let prefix: String
	var canRemove = true
	var warning: String?

	private var today: String { WorkspaceModel.today() }

	var body: some View {
		if let condition = editing.draft.conditions[safe: index] {
			VStack(alignment: .leading, spacing: Spacing.s1) {
				row(condition)
				if let warning {
					Label(warning, systemImage: "exclamationmark.triangle")
						.font(.text(.caption))
						.foregroundStyle(.textSecondary)
						.padding(.leading, Spacing.s4)
						.accessibilityIdentifier("\(prefix).condition.\(index).warning")
				}
			}
			.padding(.horizontal, Spacing.s4)
			.padding(.vertical, Spacing.s1)
			.frame(minHeight: Size.row)
		}
	}

	private func row(_ condition: RuleCondition) -> some View {
		HStack(spacing: Spacing.s2) {
			Picker("Field", selection: Binding(get: { condition.field }, set: { field in change { $0.setField(field, ofCondition: index, today: today) } })) {
				ForEach(RuleRows.including(condition.field, in: fields), id: \.self) { field in
					Text(RuleWords.field(field)).tag(field)
				}
			}
			.labelsHidden()
			.frame(width: 150, alignment: .leading)
			.accessibilityIdentifier("\(prefix).condition.\(index).field")
			Picker("Op", selection: Binding(get: { condition.op }, set: { op in change { $0.setOp(op, ofCondition: index, today: today) } })) {
				ForEach(RuleRows.including(condition.op, in: RuleMenus.ops(for: condition.field)), id: \.self) { op in
					Text(RuleWords.op(op, on: condition.field)).tag(op)
				}
			}
			.labelsHidden()
			.frame(width: 160, alignment: .leading)
			.accessibilityIdentifier("\(prefix).condition.\(index).op")
			RuleValueEditor(value: value, field: condition.field, model: context, amounts: amounts, key: "\(prefix).condition.\(index)")
				.environment(\.amountFieldLabel, "\(RuleWords.field(condition.field)) \(RuleWords.op(condition.op, on: condition.field))")
				.frame(maxWidth: .infinity, alignment: .leading)
				.accessibilityIdentifier("\(prefix).condition.\(index).value")
			RuleRows.removeButton("\(prefix).condition.\(index).remove") { change { $0.removeCondition(at: index) } }
				.disabled(!canRemove)
		}
	}

	private var value: Binding<RuleValue> {
		Binding(
			get: { editing.draft.conditions[safe: index]?.value ?? .nothing },
			set: { value in if editing.draft.conditions.indices.contains(index) { editing.draft.conditions[index].value = value } }
		)
	}

	/// A change that adds, removes or retypes a row: amount fields are rebuilt from the draft.
	private func change(_ edit: (inout RuleEditing) -> Void) {
		amounts.reset()
		edit(&editing)
	}
}

/// One Then row: what to do and its value.
struct RuleActionRow: View {
	@Binding var editing: RuleEditing
	let index: Int
	let context: any RuleValueContext
	let amounts: AmountSlots
	let choices: [RuleMenus.ActionKind]
	let prefix: String

	private var today: String { WorkspaceModel.today() }

	var body: some View {
		if let action = editing.draft.actions[safe: index] {
			row(action)
				.padding(.horizontal, Spacing.s4)
				.padding(.vertical, Spacing.s1)
				.frame(minHeight: Size.row)
		}
	}

	private func row(_ action: RuleAction) -> some View {
		let kind = RuleMenus.ActionKind(action)
		return HStack(spacing: Spacing.s2) {
			Picker("Action", selection: Binding(get: { kind }, set: { kind in if let kind { change { $0.setKind(kind, ofAction: index, today: today) } } })) {
				ForEach(RuleRows.including(kind, in: choices), id: \.self) { choice in
					Text(RuleWords.action(choice)).tag(Optional(choice))
				}
			}
			.labelsHidden()
			.frame(width: 318, alignment: .leading)
			.accessibilityIdentifier("\(prefix).action.\(index).kind")
			RuleValueEditor(value: value, field: action.op == .set ? action.field : .notes, model: context, amounts: amounts, key: "\(prefix).action.\(index)")
				.environment(\.amountFieldLabel, kind.map(RuleWords.action))
				.frame(maxWidth: .infinity, alignment: .leading)
				.accessibilityIdentifier("\(prefix).action.\(index).value")
			RuleRows.removeButton("\(prefix).action.\(index).remove") { change { $0.removeAction(at: index) } }
		}
	}

	private var value: Binding<RuleValue> {
		Binding(
			get: { editing.draft.actions[safe: index]?.value ?? .nothing },
			set: { value in if editing.draft.actions.indices.contains(index) { editing.draft.actions[index].value = value } }
		)
	}

	private func change(_ edit: (inout RuleEditing) -> Void) {
		amounts.reset()
		edit(&editing)
	}
}

enum RuleRows {
	/// The menu's choices, plus the stored one when Actual's menu wouldn't list it.
	static func including<T: Equatable>(_ current: T?, in choices: [T]) -> [T] {
		guard let current, !choices.contains(current) else { return choices }
		return choices + [current]
	}

	static func removeButton(_ identifier: String, action: @escaping () -> Void) -> some View {
		Button(action: action) {
			Image(systemName: "minus.circle")
				.accessibilityLabel("Remove")
		}
		.buttonStyle(.icon)
		.accessibilityIdentifier(identifier)
	}
}
