import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// The sentence editor: When rows, Then rows, numbered split lines and the
/// stage. The core checks the draft on Save and on Apply to existing; its
/// message shows above the buttons.
struct RuleEditorSheet: View {
	@Bindable var model: RulesModel
	@State private var amounts = AmountSlots()
	@State private var showsMore = false

	private var editing: RuleEditing {
		model.editing ?? RuleEditing(id: nil, draft: RuleDraft(stage: .default, conditionsOp: .and, conditions: [], actions: []))
	}

	private var today: String { WorkspaceModel.today() }

	var body: some View {
		TakeoverDialog(editing.isNew ? "New rule" : "Edit rule") {
			VStack(alignment: .leading, spacing: Spacing.s4) {
				conditions
				actions
				ForEach(editing.splitLines, id: \.self) { line in
					splitLine(line)
				}
				MoreOptions(identifier: "ruleEditor.more", isExpanded: $showsMore) {
					advanced
				}
				if let problem = editing.problem ?? amounts.problem {
					ProblemNote(text: problem)
						.accessibilityIdentifier("ruleEditor.problem")
				}
			}
		} footer: {
			Button("Apply to Existing…", action: preview)
				.buttonStyle(.secondary)
				.disabled(model.isPreviewing)
				.accessibilityIdentifier("ruleEditor.applyToExisting")
			Spacer()
			Button("Cancel", role: .cancel) { model.cancelEditing() }
				.buttonStyle(.secondary)
				.accessibilityIdentifier("ruleEditor.cancel")
			Button("Save", action: save)
				.buttonStyle(.primary)
				.keyboardShortcut(.defaultAction)
				.accessibilityIdentifier("ruleEditor.save")
		}
		.takeover(isPresented: Binding(get: { model.applying != nil }, set: { if !$0 { model.applying = nil } }), size: .large) {
			RuleApplySheet(model: model)
		}
		.environment(\.amountSlots, amounts)
		.tracksUnsavedEdits([editing.draft])
		.containerIdentifier("sheet.ruleEditor")
	}

	// MARK: When

	private var conditions: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			HStack(spacing: Spacing.s2) {
				Text("When")
					.font(.text(.heading, weight: .semibold))
				Picker("Match", selection: draft(\.conditionsOp)) {
					Text("all of these match").tag(RuleConditionsOp.and)
					Text("any of these match").tag(RuleConditionsOp.or)
				}
				.labelsHidden()
				.fixedSize()
				.accessibilityIdentifier("ruleEditor.conditionsOp")
			}
			GroupedRows {
				ForEach(Array(editing.draft.conditions.enumerated()), id: \.offset) { index, _ in
					if index > 0 { Divider().padding(.leading, Spacing.s4) }
					RuleConditionRow(
						editing: editingBinding, index: index, context: model, amounts: amounts,
						fields: RuleMenus.conditionFields, prefix: "ruleEditor", canRemove: editing.draft.conditions.count > 1
					)
				}
			}
			Button {
				change { $0.addCondition() }
			} label: {
				Label("Add Condition", systemImage: "plus")
			}
			.buttonStyle(.accentLink)
			.accessibilityIdentifier("ruleEditor.addCondition")
		}
	}

	// MARK: Then

	private var actions: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			Text("Then")
				.font(.text(.heading, weight: .semibold))
			let indices = editing.actionIndices(line: 0)
			if !indices.isEmpty {
				GroupedRows {
					ForEach(indices, id: \.self) { index in
						if index != indices.first { Divider().padding(.leading, Spacing.s4) }
						actionRow(index, choices: RuleMenus.actions)
					}
				}
			}
			HStack(spacing: Spacing.s4) {
				Button {
					change { $0.addAction(line: 0, today: today) }
				} label: {
					Label("Add Action", systemImage: "plus")
				}
				.accessibilityIdentifier("ruleEditor.addAction")
			}
			.buttonStyle(.accentLink)
		}
	}

	private func actionRow(_ index: Int, choices: [RuleMenus.ActionKind]) -> some View {
		RuleActionRow(editing: editingBinding, index: index, context: model, amounts: amounts, choices: choices, prefix: "ruleEditor")
	}

	// MARK: Advanced

	private var advanced: some View {
		GroupedRows {
			LabeledRow("Stage") {
				HStack(spacing: Spacing.s2) {
					WhatsThis("Stage", RuleWords.stagesExplained)
					Picker("Stage", selection: draft(\.stage)) {
						ForEach(RulesScreen.stages, id: \.self) { stage in
							Text(RuleWords.stage(stage)).tag(stage)
						}
					}
					.segmentedChoice()
					.accessibilityIdentifier("ruleEditor.stage")
				}
			}
			Divider().padding(.leading, Spacing.s4)
			LabeledRow("Split across envelopes") {
				Button {
					change { $0.addSplitLine() }
				} label: {
					Label("Add a Split", systemImage: "plus")
				}
				.buttonStyle(.secondary)
				.controlSize(.small)
				.accessibilityIdentifier("ruleEditor.addSplit")
			}
		}
	}

	// MARK: Split lines

	private func splitLine(_ line: UInt32) -> some View {
		let indices = editing.actionIndices(line: line)
		let allocation = indices.first.map { editing.draft.actions[$0] }
		return VStack(alignment: .leading, spacing: Spacing.s2) {
			HStack {
				Text("Split \(line)")
					.font(.text(.heading, weight: .semibold))
				Spacer()
				Button("Remove Split \(line)") { change { $0.removeSplitLine(line) } }
					.buttonStyle(.accentLink)
					.accessibilityIdentifier("ruleEditor.split.\(line).remove")
			}
			GroupedRows {
				if let first = indices.first, let allocation, allocation.op == .setSplitAmount {
					HStack(spacing: Spacing.s2) {
						Text(RuleWords.action(RuleActionOp.setSplitAmount))
						Picker("Allocation", selection: Binding(
							get: { RuleMenus.Allocation(allocation.value) },
							set: { choice in change { $0.setAllocation(choice, line: line) } }
						)) {
							ForEach(RuleMenus.allocations, id: \.self) { choice in
								Text(RuleWords.allocation(choice)).tag(choice)
							}
						}
						.labelsHidden()
						.fixedSize()
						.accessibilityIdentifier("ruleEditor.split.\(line).allocation")
						RuleValueEditor(value: actionValue(first), field: .amount, model: model, amounts: amounts, key: "action.\(first)")
							.environment(\.amountFieldLabel, "Split \(line)")
							.accessibilityIdentifier("ruleEditor.split.\(line).share")
						Spacer(minLength: 0)
					}
					.padding(.horizontal, Spacing.s4)
					.frame(minHeight: Size.row)
				}
				ForEach(indices.dropFirst(), id: \.self) { index in
					Divider().padding(.leading, Spacing.s4)
					actionRow(index, choices: RuleMenus.splitLineActions)
				}
			}
			Button {
				change { $0.addAction(line: line, today: today) }
			} label: {
				Label("Add Action", systemImage: "plus")
			}
			.buttonStyle(.accentLink)
			.accessibilityIdentifier("ruleEditor.split.\(line).addAction")
		}
		.containerIdentifier("ruleEditor.split.\(line)")
	}

	// MARK: Plumbing

	/// A change that adds, removes or retypes a row: amount fields are rebuilt
	/// from the draft, which they already hold.
	private func change(_ edit: (inout RuleEditing) -> Void) {
		guard var editing = model.editing else { return }
		edit(&editing)
		amounts.reset()
		model.editing = editing
	}

	private var editingBinding: Binding<RuleEditing> {
		Binding(get: { editing }, set: { model.editing = $0 })
	}

	private func draft<T>(_ path: WritableKeyPath<RuleDraft, T>) -> Binding<T> {
		Binding(get: { editing.draft[keyPath: path] }, set: { model.editing?.draft[keyPath: path] = $0 })
	}

	private func actionValue(_ index: Int) -> Binding<RuleValue> {
		Binding(
			get: { model.editing?.draft.actions[safe: index]?.value ?? .nothing },
			set: { value in if model.editing?.draft.actions.indices.contains(index) == true { model.editing?.draft.actions[index].value = value } }
		)
	}

	private func save() {
		Task {
			guard await amounts.commitAll() else { return }
			await model.save()
		}
	}

	private func preview() {
		Task {
			guard await amounts.commitAll(), let draft = model.editing?.draft else { return }
			await model.preview(.draft(draft: draft))
		}
	}
}

extension Array {
	subscript(safe index: Int) -> Element? {
		indices.contains(index) ? self[index] : nil
	}
}

/// The editor's amount fields, kept across renders so typing isn't lost.
/// Each writes its amount into the draft as it reads, and Save reads them all
/// through the core first.
@MainActor
@Observable
final class AmountSlots {
	@ObservationIgnored private var fields: [String: AmountFieldModel] = [:]
	@ObservationIgnored private var writers: [String: (Int64) -> Void] = [:]
	/// The fields that keep themselves.
	@ObservationIgnored private var held: Set<String> = []
	/// Words typed into a list and not added to it yet.
	@ObservationIgnored private var unadded: [String: () -> Void] = [:]
	private var unreadable: AmountFieldModel?
	/// What holds text the draft may not have yet, such as an amount that can't be read.
	private var typed: Set<String> = []
	var isTyped: Bool { !typed.isEmpty }
	/// Goes up when every field that keeps itself should show what's in the draft again.
	private(set) var openings = 0

	/// Why the last `commitAll` stopped, until that field is typed in again or goes away.
	var problem: String? { unreadable?.problem }

	func field(_ key: String, amount: Int64, model: any RuleValueContext, write: @escaping (Int64) -> Void) -> AmountFieldModel {
		writers[key] = write
		if let field = fields[key] { return field }
		let field = AmountFieldModel(amount: amount, style: model.numberStyle, reader: model.reader)
		fields[key] = field
		return field
	}

	/// A field that keeps itself, for as long as it's on screen.
	func hold(_ field: AmountFieldModel, as key: String, write: @escaping (Int64) -> Void) {
		if let old = fields[key], old !== field, old === unreadable { unreadable = nil }
		(fields[key], writers[key]) = (field, write)
		held.insert(key)
	}

	/// A list whose Add field may still hold a word when they save.
	func holdList(as key: String, add: @escaping () -> Void) {
		unadded[key] = add
	}

	func type(_ key: String, _ isTyped: Bool) {
		if isTyped { typed.insert(key) } else { typed.remove(key) }
	}

	func drop(_ key: String) {
		type(key, false)
		if let field = fields.removeValue(forKey: key), field === unreadable { unreadable = nil }
		writers[key] = nil
		unadded[key] = nil
		held.remove(key)
	}

	func reopen() {
		openings += 1
		unreadable = nil
	}

	func reset() {
		fields = fields.filter { held.contains($0.key) }
		writers = writers.filter { held.contains($0.key) }
		unreadable = nil
	}

	/// False when a field can't be read, and then `problem` says why.
	func commitAll() async -> Bool {
		var readable = true
		unreadable = nil
		unadded.values.forEach { $0() }
		for (key, field) in fields.sorted(by: { $0.key < $1.key }) {
			if let amount = await field.commit() {
				writers[key]?(amount)
			} else {
				readable = false
				if fields[key] === field { unreadable = unreadable ?? field }
			}
		}
		return readable
	}
}

extension EnvironmentValues {
	/// The amounts an editor reads before it saves.
	@Entry var amountSlots: AmountSlots?
}

/// The value part of a When or Then row, chosen by the value's kind.
struct RuleValueEditor: View {
	@Binding var value: RuleValue
	let field: RuleField?
	let model: any RuleValueContext
	let amounts: AmountSlots
	let key: String

	var body: some View {
		switch value {
		case .id(let id):
			IdPicker(selection: Binding(get: { id }, set: { value = .id(id: $0) }), field: field, names: model.names)
		case .ids(let ids):
			IdList(ids: Binding(get: { ids }, set: { value = .ids(ids: $0) }), field: field, names: model.names)
		case .text(let text):
			TextField("Text", text: Binding(get: { text }, set: { value = .text(text: $0) }))
				.veritasField()
				.labelsHidden()
		case .texts(let texts):
			TextList(texts: Binding(get: { texts }, set: { value = .texts(texts: $0) }), identifier: "ruleEditor.addValue")
		case .amount(let amount):
			AmountValueField(slots: amounts, key: key, amount: amount, model: model) { value = .amount(amount: $0) }
		case .amountRange(let low, let high):
			HStack(spacing: Spacing.s2) {
				AmountValueField(slots: amounts, key: "\(key).low", amount: low, model: model, label: "Lowest amount") { new in
					if case .amountRange(_, let high) = value { value = .amountRange(num1: new, num2: high) }
				}
				Text("and").foregroundStyle(.textSecondary).fixedSize()
				AmountValueField(slots: amounts, key: "\(key).high", amount: high, model: model, label: "Highest amount") { new in
					if case .amountRange(let low, _) = value { value = .amountRange(num1: low, num2: new) }
				}
			}
		case .date(let date):
			dayPicker(date)
		case .dateRange(let first, let second):
			HStack(spacing: Spacing.s2) {
				dayPicker(first) { new in
					if case .dateRange(_, let second) = value { value = .dateRange(num1: new, num2: second) }
				}
				Text("and").foregroundStyle(.textSecondary).fixedSize()
				dayPicker(second) { new in
					if case .dateRange(let first, _) = value { value = .dateRange(num1: first, num2: new) }
				}
			}
		case .month(let month):
			dayPicker("\(month)-01")
		case .year(let year):
			dayPicker(String(format: "%04d-01-01", year))
		case .bool(let flag):
			Picker("Value", selection: Binding(get: { flag }, set: { value = .bool(value: $0) })) {
				Text(RuleWords.yesOrNo(true)).tag(true)
				Text(RuleWords.yesOrNo(false)).tag(false)
			}
			.labelsHidden()
			.fixedSize()
		case .percent(let percent):
			HStack(spacing: Spacing.s1) {
				NumberField("Percent", percent: percent, style: model.numberStyle) { value = .percent(percent: $0) }
					.frame(width: 70)
				Text("%").foregroundStyle(.textSecondary)
			}
		case .nothing:
			EmptyView()
		case .template(let template):
			ActualRunsField(label: "Template", text: Binding(get: { template }, set: { value = .template(template: $0) }))
		case .formula(let formula):
			ActualRunsField(label: "Formula", text: Binding(get: { formula }, set: { value = .formula(formula: $0) }))
		case .raw(let json):
			Text(json)
				.font(.text(.caption))
				.foregroundStyle(.textSecondary)
				.lineLimit(1)
		}
	}

	private func dayPicker(_ day: String) -> some View {
		dayPicker(day) { value = .date(date: $0) }
	}

	private func dayPicker(_ day: String, write: @escaping (String) -> Void) -> some View {
		DatePicker("Date", selection: Binding(
			get: { Self.date(day) ?? AppClock.shared.now },
			set: { write(WorkspaceModel.today($0)) }
		), displayedComponents: .date)
		.veritasDatePicker()
		.labelsHidden()
		.fixedSize()
	}

	static func date(_ day: String) -> Date? {
		CivilDate.date(day)
	}
}

/// Fred's BL-3: a template or formula is edited as text, and Veritas never
/// shows what it would produce.
private struct ActualRunsField: View {
	let label: String
	@Binding var text: String

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s1) {
			TextField(label, text: $text, axis: .vertical)
				.font(.system(.body, design: .monospaced))
				.veritasField()
				.labelsHidden()
				.lineLimit(1...4)
			Text("Actual works this out when it runs the rule.")
				.font(.text(.caption))
				.foregroundStyle(.textSecondary)
		}
	}
}

private struct AmountValueField: View {
	let slots: AmountSlots
	let key: String
	let amount: Int64
	let model: any RuleValueContext
	var label: String?
	let write: (Int64) -> Void

	var body: some View {
		let field = slots.field(key, amount: amount, model: model, write: write)
		AmountTextField(field: field, takesFocus: false, label: label)
			.frame(width: 110)
			.task(id: field.text) {
				guard !field.isUntouched, let read = try? await model.reader.evaluate(field.text, style: model.numberStyle), !Task.isCancelled else { return }
				write(read)
			}
	}
}

/// A payee, account, category or category group, from the budget's names.
private struct IdPicker: View {
	@Binding var selection: String?
	let field: RuleField?
	let names: BudgetNames
	@Environment(\.identities) private var identities

	var body: some View {
		Picker(RuleWords.field(field ?? .payee), selection: $selection) {
			Text(RuleWords.empty(field ?? .payee)).tag(String?.none)
			Divider()
			switch field {
			case .account:
				ForEach(names.accounts, id: \.id) { account in
					AccountMenuLabel(name: account.name, shown: identities.shown(forAccount: account.id, name: account.name), account: account.id).tag(String?.some(account.id))
				}
			case .category:
				ForEach(names.categoryGroups, id: \.id) { group in
					Section(group.name) {
						ForEach(group.envelopes, id: \.id) { Text($0.name).tag(String?.some($0.id)) }
					}
				}
			case .categoryGroup:
				ForEach(names.categoryGroups, id: \.id) { Text($0.name).tag(String?.some($0.id)) }
			default:
				ForEach(names.payees, id: \.id) { Text(names.payeeLabel($0, receives: nil)).tag(String?.some($0.id)) }
			}
		}
		.formPicker(upTo: 240)
	}
}

/// `one of` on payees, accounts, categories or groups: the chosen names, and a menu to add more.
private struct IdList: View {
	@Binding var ids: [String]
	let field: RuleField?
	let names: BudgetNames

	private var choices: [(id: String, name: String)] {
		switch field {
		case .account: names.accounts.map { ($0.id, $0.name) }
		case .category: names.categoryGroups.flatMap(\.envelopes).map { ($0.id, $0.name) }
		case .categoryGroup: names.categoryGroups.map { ($0.id, $0.name) }
		default: names.payees.map { ($0.id, names.payeeLabel($0, receives: nil)) }
		}
	}

	var body: some View {
		FlowTokens(items: ids.map { id in (id, choices.first { $0.id == id }?.name ?? id) }) { id in
			ids.removeAll { $0 == id }
		} adder: {
			Menu("Add") {
				ForEach(choices.filter { !ids.contains($0.id) }, id: \.id) { choice in
					Button(choice.name) { ids.append(choice.id) }
				}
			}
			.fixedSize()
			.accessibilityIdentifier("ruleEditor.addValue")
		}
	}
}

/// `one of` on text: each entry stays whole, commas included.
struct TextList: View {
	@Binding var texts: [String]
	let identifier: String
	@State private var typed = ""
	@State private var key = UUID().uuidString
	@Environment(\.amountSlots) private var slots

	var body: some View {
		let _ = slots?.holdList(as: key, add: add)
		FlowTokens(items: texts.map { ($0, $0) }) { text in
			texts.removeAll { $0 == text }
		} adder: {
			TextField("Add", text: $typed)
				.veritasField()
				.labelsHidden()
				.frame(width: 110)
				.onSubmit(add)
				.accessibilityIdentifier(identifier)
		}
		.onDisappear { slots?.drop(key) }
		.onChange(of: slots?.openings) { typed = "" }
		.onChange(of: typed.allSatisfy(\.isWhitespace)) { slots?.type(key, !$1) }
	}

	private func add() {
		let entry = typed.trimmingCharacters(in: .whitespaces)
		if !entry.isEmpty, !texts.contains(entry) { texts.append(entry) }
		typed = ""
	}
}

private struct FlowTokens<Adder: View>: View {
	let items: [(id: String, name: String)]
	let remove: (String) -> Void
	@ViewBuilder let adder: Adder

	var body: some View {
		WrappingRow(spacing: Spacing.s1) {
			ForEach(items, id: \.id) { item in
				Button {
					remove(item.id)
				} label: {
					HStack(spacing: Spacing.s0) {
						Text(item.name).lineLimit(1)
						Image(systemName: "xmark").imageScale(.small).foregroundStyle(.textSecondary)
					}
				}
				.buttonStyle(.secondary)
				.controlSize(.small)
				.fixedSize()
				.accessibilityLabel("Remove \(item.name)")
			}
			adder
		}
	}
}

/// Left to right, starting a new line when the next item doesn't fit.
private struct WrappingRow: Layout {
	let spacing: CGFloat

	func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
		let frames = place(subviews, width: proposal.width ?? .infinity)
		let width = frames.map(\.maxX).max() ?? 0
		return CGSize(width: proposal.width.map { min($0, width) } ?? width, height: frames.map(\.maxY).max() ?? 0)
	}

	func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
		for (subview, frame) in zip(subviews, place(subviews, width: bounds.width)) {
			subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
		}
	}

	private func place(_ subviews: Subviews, width: CGFloat) -> [CGRect] {
		var frames: [CGRect] = []
		var origin = CGPoint.zero
		var lineHeight: CGFloat = 0
		for subview in subviews {
			let size = subview.sizeThatFits(.unspecified)
			if origin.x > 0, origin.x + size.width > width {
				origin = CGPoint(x: 0, y: origin.y + lineHeight + spacing)
				lineHeight = 0
			}
			frames.append(CGRect(origin: origin, size: CGSize(width: min(size.width, width), height: size.height)))
			origin.x += size.width + spacing
			lineHeight = max(lineHeight, size.height)
		}
		return frames
	}
}
