import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// The fields of one what-if event, for each `ScenarioChange` kind (FC-3).
/// Register amounts and a goal's budget amount each have their own field,
/// so switching kinds never reads an amount at the wrong scale.
private struct EventFields: View {
	@Environment(\.identities) private var identities
	let model: WhatIfsModel
	@Binding var draft: ScenarioDraft
	let registerAmount: AmountFieldModel
	let budgetAmount: AmountFieldModel
	let cancel: () -> Void

	@State private var showsMore = false

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			GroupedRows {
				Divided {
					LabeledRow("Kind") {
						Picker("Kind", selection: $draft.kind) {
							ForEach(ScenarioDraft.Kind.allCases, id: \.self) { Text($0.title).tag($0) }
						}
						.labelsHidden()
						.fixedSize()
						.accessibilityIdentifier("whatIf.kind")
					}
					switch draft.kind {
					case .oneTime:
						LabeledRow("Date") { datePicker }
						accountRow
						directionRow(down: "Money out", up: "Money in")
						amountRow(registerAmount)
					case .recurring:
						LabeledRow("Starts") { datePicker }
						repeatsRow
						accountRow
						directionRow(down: "Money out", up: "Money in")
						amountRow(registerAmount)
					case .categoryPercent:
						categoryRow(model.expenseCategories, optional: false)
						directionRow(down: "Decrease", up: "Increase")
						percentRow
						startRow
					case .incomeChange:
						incomeRow
						accountRow
						byRow
						directionRow(down: "Decrease", up: "Increase")
						if draft.incomeByPercent { percentRow } else { amountRow(registerAmount, caption: "a month") }
						startRow
					case .goalContribution:
						goalRow
						amountRow(budgetAmount, caption: "a month")
						startRow
					}
				}
			}
			MoreOptions(identifier: "whatIf.more", isExpanded: $showsMore) {
				GroupedRows {
					Divided {
						if draft.kind == .oneTime || draft.kind == .recurring {
							categoryRow(model.expenseCategories + model.incomeCategories, optional: true)
						}
						if draft.kind != .oneTime { endRow }
					}
				}
			}
		}
		.onAppear { showsMore = draft.endMonth != nil || (draft.categoryID != nil && (draft.kind == .oneTime || draft.kind == .recurring)) }
	}

	private var repeatsRow: some View {
		LabeledRow("Repeats") {
			HStack(spacing: Spacing.s2) {
				Text("Every")
				TextField("Count", value: $draft.cadenceCount, format: .number)
					.veritasField()
					.frame(width: 44)
					.multilineTextAlignment(.trailing)
					.accessibilityIdentifier("whatIf.cadenceCount")
				Picker("Unit", selection: $draft.cadenceUnit) {
					Text(draft.cadenceCount == 1 ? "month" : "months").tag(ScenarioDraft.CadenceUnit.months)
					Text(draft.cadenceCount == 1 ? "week" : "weeks").tag(ScenarioDraft.CadenceUnit.weeks)
				}
				.labelsHidden()
				.fixedSize()
			}
		}
	}

	private var incomeRow: some View {
		LabeledRow("Income") {
			Picker("Income", selection: $draft.categoryID) {
				Text("All income").tag(String?.none)
				categoryOptions(model.incomeCategories)
			}
			.labelsHidden()
			.fixedSize()
			.accessibilityIdentifier("whatIf.income")
		}
	}

	private var byRow: some View {
		LabeledRow("By") {
			Picker("By", selection: $draft.incomeByPercent) {
				Text("Amount").tag(false)
				Text("Percent").tag(true)
			}
			.segmentedChoice()
		}
	}

	private var goalRow: some View {
		LabeledRow("Goal") {
			Picker("Goal", selection: $draft.goalID) {
				Text("Choose").tag(String?.none)
				ForEach(model.activeGoals, id: \.id) { Text($0.name).tag(String?.some($0.id)) }
			}
			.labelsHidden()
			.fixedSize()
			.accessibilityIdentifier("whatIf.goal")
		}
	}

	private var datePicker: some View {
		DatePicker(
			"Date",
			selection: Binding(get: { CivilDate.date(draft.date) ?? AppClock.shared.now }, set: { draft.date = CivilDate.text($0) }),
			in: (CivilDate.date(model.today) ?? AppClock.shared.now)...,
			displayedComponents: .date
		)
		.veritasDatePicker()
		.labelsHidden()
		.accessibilityIdentifier("whatIf.date")
	}

	@ViewBuilder private var accountRow: some View {
		LabeledRow("Account") {
			Picker("Account", selection: $draft.accountID) {
				Text("Choose").tag(String?.none)
				ForEach(model.accounts, id: \.id) { account in
					AccountMenuLabel(name: account.name, shown: identities.shown(forAccount: account.id, name: account.name), account: account.id).tag(String?.some(account.id))
				}
			}
			.labelsHidden()
			.fixedSize()
			.accessibilityIdentifier("whatIf.account")
		}
	}

	@ViewBuilder private func categoryRow(_ groups: [EnvelopeGroup], optional: Bool) -> some View {
		LabeledRow("Category") {
			Picker("Category", selection: $draft.categoryID) {
				Text(optional ? "None" : "Choose").tag(String?.none)
				categoryOptions(groups)
			}
			.labelsHidden()
			.fixedSize()
			.accessibilityIdentifier("whatIf.category")
		}
	}

	@ViewBuilder private func categoryOptions(_ groups: [EnvelopeGroup]) -> some View {
		ForEach(groups, id: \.id) { group in
			Section(group.name) {
				ForEach(group.envelopes, id: \.id) { Text($0.name).tag(String?.some($0.id)) }
			}
		}
	}

	@ViewBuilder private func directionRow(down: String, up: String) -> some View {
		LabeledRow("Direction") {
			Picker("Direction", selection: $draft.direction) {
				Text(down).tag(ScenarioDraft.Direction.down)
				Text(up).tag(ScenarioDraft.Direction.up)
			}
			.segmentedChoice()
			.accessibilityIdentifier("whatIf.direction")
		}
	}

	@ViewBuilder private func amountRow(_ field: AmountFieldModel, caption: String? = nil) -> some View {
		LabeledRow("Amount") {
			HStack(spacing: Spacing.s2) {
				AmountTextField(field: field, takesFocus: false) { exit in
					if exit == .cancel { cancel() }
				}
				.frame(width: 140, height: 26)
				if let caption {
					Text(caption).foregroundStyle(.textSecondary)
				}
			}
		}
	}

	@ViewBuilder private var percentRow: some View {
		LabeledRow("Percent") {
			HStack(spacing: Spacing.s2) {
				TextField("10", text: $draft.percentText)
					.veritasField()
					.multilineTextAlignment(.trailing)
					.frame(width: 80)
					.accessibilityIdentifier("whatIf.percent")
				Text("%")
			}
		}
	}

	@ViewBuilder private var startRow: some View {
		LabeledRow("From") {
			Picker("From", selection: $draft.startMonth) {
				ForEach(model.months, id: \.self) { Text(ReportPeriod.monthYear($0)).tag($0) }
			}
			.labelsHidden()
			.fixedSize()
			.accessibilityIdentifier("whatIf.from")
		}
	}

	@ViewBuilder private var endRow: some View {
		LabeledRow("Through") {
			Picker("Through", selection: $draft.endMonth) {
				Text("No end").tag(Month?.none)
				ForEach(model.months, id: \.self) { Text(ReportPeriod.monthYear($0)).tag(Month?.some($0)) }
			}
			.labelsHidden()
			.fixedSize()
			.accessibilityIdentifier("whatIf.through")
		}
	}
}

/// The amount fields and the draft an event editor works on.
@MainActor
private struct EventForm {
	var draft: ScenarioDraft
	let registerAmount: AmountFieldModel
	let budgetAmount: AmountFieldModel

	init(model: WhatIfsModel, draft: ScenarioDraft) {
		self.draft = draft
		let register = !draft.kind.isBudgetMove ? draft.magnitude : 0
		let budget = draft.kind.isBudgetMove ? draft.magnitude : 0
		registerAmount = AmountFieldModel(amount: register, style: model.numberStyle, reader: model.registerReader)
		budgetAmount = AmountFieldModel(amount: budget, style: model.numberStyle, reader: model.budgetReader)
	}

	/// The change to send, or the line to show under the fields. Amounts and
	/// percents are read by the core.
	func change(model: WhatIfsModel) async -> Result<ScenarioChange, ScenarioDraft.Problem> {
		var magnitude: Int64 = 0
		var percent: Int64?
		if draft.usesAmountField {
			let field = draft.kind.isBudgetMove ? budgetAmount : registerAmount
			guard let amount = await field.commit() else {
				return .failure(ScenarioDraft.Problem(message: field.problem ?? "Enter an amount."))
			}
			magnitude = amount
		} else {
			switch await model.basisPoints(draft.percentText) {
			case .success(let points): percent = points
			case .failure(let problem): return .failure(problem)
			}
		}
		do {
			return .success(try draft.change(magnitude: magnitude, percent: percent))
		} catch {
			return .failure(error)
		}
	}
}

/// Adds an event to a what-if, or changes one. The core checks it: a date
/// before today, an end before the start and a bad percent come back here.
struct EventSheet: View {
	let model: WhatIfsModel
	let editing: EventEditing
	@State private var form: EventForm
	@State private var problem: String?
	@Environment(\.dismiss) private var dismiss

	init(model: WhatIfsModel, editing: EventEditing) {
		self.model = model
		self.editing = editing
		let draft = editing.event.map { ScenarioDraft($0.change, today: model.today, decimalSeparator: model.format.decimalSeparator) } ?? model.newDraft()
		_form = State(initialValue: EventForm(model: model, draft: draft))
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s4) {
			Text(editing.event == nil ? "Add event to \(editing.scenario.name)" : "Edit event")
				.font(.text(.title, weight: .semibold))
			if editing.event?.inThePast == true {
				Text("This event is in the past. Move it to today or later, or remove it.")
					.foregroundStyle(.textSecondary)
			}
			EventFields(model: model, draft: $form.draft, registerAmount: form.registerAmount, budgetAmount: form.budgetAmount) { dismiss() }
			if let problem {
				ProblemNote(text: problem).accessibilityIdentifier("whatIf.problem")
			}
			HStack {
				Spacer()
				Button("Cancel", role: .cancel) { dismiss() }
					.buttonStyle(.secondary)
					.keyboardShortcut(.cancelAction)
				Button(editing.event == nil ? "Add event" : "Save", action: save)
					.buttonStyle(.primary)
					.keyboardShortcut(.defaultAction)
					.accessibilityIdentifier("whatIf.save")
			}
		}
		.padding(Spacing.s5)
		.frame(width: 520)
		.containerIdentifier("sheet.whatIfEvent")
	}

	private func save() {
		Task {
			problem = nil
			switch await form.change(model: model) {
			case .failure(let failure):
				problem = failure.message
			case .success(let change):
				let show: (String) -> Void = { problem = $0 }
				let done = if let event = editing.event {
					await model.edit(event.id, in: editing.scenario.id, to: change, inline: show)
				} else {
					await model.add(change, to: editing.scenario.id, inline: show)
				}
				if done { dismiss() }
			}
		}
	}
}

/// "Add what-if": a name and its first event, saved as one undo step. A
/// what-if with no events would draw on top of the baseline, so it starts
/// with one.
struct NewWhatIfSheet: View {
	let model: WhatIfsModel
	@State private var newWhatIf: NewWhatIf
	@State private var form: EventForm
	@FocusState private var isNameFocused: Bool
	@Environment(\.dismiss) private var dismiss

	init(model: WhatIfsModel) {
		self.model = model
		_newWhatIf = State(initialValue: NewWhatIf(model: model))
		_form = State(initialValue: EventForm(model: model, draft: model.newDraft()))
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s4) {
			Text("New what-if")
				.font(.text(.title, weight: .semibold))
			GroupedRows {
				LabeledRow("Name") {
					TextField("Name", text: $newWhatIf.name)
						.veritasField()
						.labelsHidden()
						.frame(width: 260)
						.focused($isNameFocused)
						.accessibilityIdentifier("whatIf.name")
				}
			}
			EventFields(model: model, draft: $form.draft, registerAmount: form.registerAmount, budgetAmount: form.budgetAmount) { dismiss() }
			if let problem = newWhatIf.problem {
				ProblemNote(text: problem).accessibilityIdentifier("whatIf.problem")
			}
			HStack {
				Spacer()
				Button("Cancel", role: .cancel) { dismiss() }
					.buttonStyle(.secondary)
					.keyboardShortcut(.cancelAction)
				Button("Add what-if", action: save)
					.buttonStyle(.primary)
					.keyboardShortcut(.defaultAction)
					.disabled(newWhatIf.trimmedName.isEmpty)
					.accessibilityIdentifier("whatIf.create")
			}
		}
		.padding(Spacing.s5)
		.frame(width: 520)
		.defaultFocus($isNameFocused, true)
		.task { if model.names == .empty { await model.load() } }
		.containerIdentifier("sheet.newWhatIf")
	}

	private func save() {
		Task {
			newWhatIf.show(nil)
			switch await form.change(model: model) {
			case .failure(let failure):
				newWhatIf.show(failure.message)
			case .success(let change):
				if await newWhatIf.save(change) != nil { dismiss() }
			}
		}
	}
}

struct RenameWhatIfSheet: View {
	let model: WhatIfsModel
	let scenario: ScenarioSummary
	@State private var name: String
	@State private var problem: String?
	@Environment(\.dismiss) private var dismiss

	init(model: WhatIfsModel, scenario: ScenarioSummary) {
		self.model = model
		self.scenario = scenario
		_name = State(initialValue: scenario.name)
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s4) {
			Text("Rename \(scenario.name)")
				.font(.text(.title, weight: .semibold))
			TextField("Name", text: $name)
				.veritasField()
				.accessibilityIdentifier("whatIf.rename.name")
			if let problem {
				ProblemNote(text: problem)
			}
			HStack {
				Spacer()
				Button("Cancel", role: .cancel) { dismiss() }
					.buttonStyle(.secondary)
					.keyboardShortcut(.cancelAction)
				Button("Rename") {
					Task {
						problem = nil
						if await model.rename(scenario.id, to: name.trimmingCharacters(in: .whitespaces), inline: { problem = $0 }) { dismiss() }
					}
				}
				.buttonStyle(.primary)
				.keyboardShortcut(.defaultAction)
				.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
				.accessibilityIdentifier("whatIf.rename.save")
			}
		}
		.padding(Spacing.s5)
		.frame(width: 400)
		.containerIdentifier("sheet.renameWhatIf")
	}
}

private struct Divided<Content: View>: View {
	@ViewBuilder let content: Content

	var body: some View {
		Group(subviews: content) { subviews in
			ForEach(subviews.indices, id: \.self) { index in
				if index > 0 { Divider().overlay(Color.separator).padding(.leading, Spacing.s4) }
				subviews[index]
			}
		}
	}
}
