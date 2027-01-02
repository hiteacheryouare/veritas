import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Closing an envelope or a goal, and covering one from several places
/// (design/layouts.md §14 and §15).
struct BudgetSplit: View {
	@State private var model: BudgetSplitModel
	@State private var showsFilers = false
	@State private var press = SavePress()
	/// The added row whose field takes the keys as it appears.
	@State private var newestRow: Int?
	@FocusState private var isConfirmFocused: Bool
	@Environment(\.dismissTakeover) private var dismiss
	@Environment(ToastCenter.self) private var toasts: ToastCenter?

	init(_ model: BudgetSplitModel) {
		_model = State(initialValue: model)
	}

	var body: some View {
		TakeoverDialog(SplitWords.title(model.job, name: model.name)) {
			VStack(alignment: .leading, spacing: Spacing.s5) {
				if let failure = model.failure {
					LoadFailureView(failure: failure, place: .card) { await model.open() }
				} else if !model.isReady {
					ScreenState(kind: .loading)
						.frame(maxWidth: .infinity, minHeight: 280)
				} else {
					content
				}
			}
		} footer: {
			Button("Cancel", role: .cancel) { dismiss() }
				.buttonStyle(.secondary)
			SaveButton(SplitWords.confirm(model.job), press: press, action: save)
				.buttonStyle(.primary)
				.keyboardShortcut(.defaultAction)
				.focused($isConfirmFocused)
				.disabled(!model.canSave && !model.linesToRead.asksForMissing)
				.accessibilityIdentifier("split.confirm")
		}
		.focusOnAppear($isConfirmFocused)
		.task { await model.open() }
		.readsBeforeSaving(model.linesToRead, $press)
		.task(id: model.signature) { await model.refresh() }
		.onChange(of: rest) { _, rest in announce(rest) }
		.onChange(of: model.isSaved) { _, isSaved in if isSaved, !press.isBusy { finish() } }
		.tracksUnsavedEdits([model.rows.map { $0.place?.categoryId }, model.rows.map { $0.field?.text }, model.movesLater], isReady: model.isReady)
		.containerIdentifier("sheet.split")
	}

	@ViewBuilder private var content: some View {
		Text(SplitWords.explanation(model.job, balance: model.balance))
			.fixedSize(horizontal: false, vertical: true)
		balance
		if !model.rows.isEmpty { places }
		if let closing = model.closing, !closing.laterBudget.isEmpty || closing.belowZero != nil || !closing.schedules.isEmpty || !closing.rules.isEmpty || movesBudget(closing) {
			VStack(alignment: .leading, spacing: Spacing.s3) {
				if !closing.laterBudget.isEmpty { later(closing) }
				if closing.belowZero != nil { laterWarning }
				if !closing.schedules.isEmpty || !closing.rules.isEmpty { filers(closing) }
				if movesBudget(closing) {
					Text(SplitWords.restoring(model.job))
						.font(.text(.caption))
						.foregroundStyle(.textSecondary)
						.fixedSize(horizontal: false, vertical: true)
				}
			}
		}
		if model.closing == nil { laterWarning }
		if let problem = model.problem {
			ProblemNote(text: problem)
				.accessibilityIdentifier("split.problem")
				.revealsInDialog("split.problem")
		}
	}

	private func movesBudget(_ closing: ClosePreview) -> Bool {
		model.balance != 0 || (model.movesLater && !closing.laterBudget.isEmpty)
	}

	private var balance: some View {
		HStack(spacing: Spacing.s3) {
			if let goal = model.goal {
				GoalRing(goal: goal, tone: GoalWords(goal, format: model.format).tone, size: Size.ring, lineWidth: 5)
			}
			Text(SplitWords.balanceLabel(model.balance))
				.font(.text(.heading, weight: .semibold))
			Spacer(minLength: Spacing.s4)
			Text(model.format.amount(model.balance < 0 ? -model.balance : model.balance))
				.font(.figures(.title, weight: .semibold))
				.foregroundStyle(model.isShort ? Color(ColorToken.moneyOverspent) : Color.textPrimary)
				.accessibilityIdentifier("split.balance")
		}
		.accessibilityElement(children: .combine)
	}

	private var places: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			HStack {
				SectionHeader(SplitWords.section(model.balance))
				if model.canSplitEvenly {
					Button(SplitWords.splitEvenly) { model.splitEvenly() }
						.buttonStyle(.ghost)
						.padding(.trailing, -Spacing.s2)
						.accessibilityIdentifier("split.evenly")
				}
			}
			GroupedRows {
				ForEach(Array(model.rows.enumerated()), id: \.element.id) { index, row in
					VStack(spacing: 0) {
						if index > 0 { Divider().padding(.leading, Spacing.s4) }
						SplitRowView(model: model, row: row, takesFocus: row.id == newestRow, addRow: addRow)
					}
					.motionTransition(.reveal)
				}
			}
			.motion(.settle, value: model.rows.map(\.id))
			if let split = model.split, split.unassigned < 0 {
				ProblemNote(text: SplitWords.over(model.format.currency(-split.unassigned), isShort: model.isShort))
					.accessibilityIdentifier("split.over")
					.revealsInDialog("split.over")
			}
			Button(action: addRow) {
				Label(SplitWords.addRow, systemImage: "plus")
			}
			.buttonStyle(.ghost)
			.padding(.leading, -Spacing.s2)
			.disabled(!model.canAddRow)
			.accessibilityIdentifier("split.add")
		}
	}

	private func later(_ closing: ClosePreview) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			Text(SplitWords.later(model.format.currency(closing.laterTotal), months: closing.laterBudget.count, moving: model.movesLater))
				.fixedSize(horizontal: false, vertical: true)
			HStack(spacing: Spacing.s2) {
				Toggle(SplitWords.moveLater, isOn: $model.movesLater)
					.toggleStyle(.checkbox).veritasToggle()
					.accessibilityIdentifier("split.moveLater")
				if model.movesLater {
					PlacePicker(title: SplitWords.moveLater, place: model.laterPlace, name: model.name(of: model.laterPlace), envelopes: model.envelopes) {
						model.chosenLaterPlace = $0
					}
					.accessibilityIdentifier("split.laterPlace")
				}
			}
			.frame(minHeight: Size.control)
		}
	}

	private func filers(_ closing: ClosePreview) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s1) {
			Button(SplitWords.stillPoints(rules: closing.rules.count, schedules: closing.schedules.count)) { showsFilers.toggle() }
				.buttonStyle(.accentLink)
				.accessibilityIdentifier("split.filers")
			if showsFilers {
				ForEach(closing.schedules, id: \.id) { Text($0.name ?? SplitWords.unnamedSchedule).lineLimit(1) }
				if !closing.rules.isEmpty { Text(SplitWords.ruleCount(closing.rules.count)) }
			}
			Text(SplitWords.stillPointsDetail)
				.font(.text(.caption))
				.fixedSize(horizontal: false, vertical: true)
		}
		.foregroundStyle(.textSecondary)
	}

	@ViewBuilder private var laterWarning: some View {
		if let warning = model.laterWarning {
			SplitWarning(text: warning)
				.accessibilityIdentifier("split.belowZeroLater")
				.revealsInDialog("split.belowZeroLater")
		}
	}

	/// The first row's amount, which follows the others.
	private var rest: Int64? {
		model.rows.count > 1 ? model.split?.rows.first?.amount : nil
	}

	private func announce(_ rest: Int64?) {
		guard let rest else { return }
		AccessibilityNotification.Announcement(SplitWords.spokenRest(model.format.currency(rest))).post()
	}

	private func addRow() {
		newestRow = model.addRow()
	}

	private func save() {
		$press.save(SplitWords.confirm(model.job), lines: { model.linesToRead }, why: { model.problem }, by: { await model.save(having: $0) }, then: finish)
	}

	/// However it was saved: from here, or by Try Again on the alert over it.
	private func finish(sayingToo rest: String? = nil) {
		dismiss()
		let done = SplitWords.done(model.job, name: model.name)
		let icon: ToastIcon = switch model.job {
		case .close, .closeGoal: .archived
		case .cover: .budgetMoved
		}
		toasts?.offerUndo(done, icon: icon, in: model.workspace, spoken: rest.map { "\(done). \($0)" })
	}
}

private struct SplitWarning: View {
	let text: String

	var body: some View {
		Label {
			Text(text)
		} icon: {
			Image(systemName: "exclamationmark.triangle.fill").imageScale(.small)
		}
		.font(.text(.caption))
		.foregroundStyle(Color.tone(.warning, .ink))
		.fixedSize(horizontal: false, vertical: true)
	}
}

private struct SplitRowView: View {
	let model: BudgetSplitModel
	let row: BudgetSplitModel.Row
	let takesFocus: Bool
	let addRow: () -> Void

	private var preview: SplitRowPreview? { model.preview(of: row) }
	private var isToBudget: Bool { row.place?.categoryId == nil }

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s1) {
			HStack(spacing: Spacing.s3) {
				PlacePicker(
					title: SplitWords.section(model.balance), place: row.place, name: row.place.map(model.name(of:)) ?? "",
					envelopes: model.choices(for: row), offersToBudget: model.offersToBudget(row)
				) { model.setPlace($0, for: row.id) }
				.accessibilityIdentifier("split.place.\(position)")
				Spacer(minLength: Spacing.s2)
				amount
				Button {
					model.removeRow(row.id)
				} label: {
					Image(systemName: "xmark")
				}
				.buttonStyle(.icon)
				.controlSize(.small)
				.keyboardShortcut(model.rows.count > 1 && row.id == model.rows.last?.id ? KeyboardShortcut(.delete, modifiers: .command) : nil)
				.help(SplitWords.removeRow)
				.accessibilityLabel(SplitWords.removeRow)
				.accessibilityIdentifier("split.remove.\(position)")
				.opacity(model.rows.count > 1 ? 1 : 0)
				.disabled(model.rows.count < 2)
				.accessibilityHidden(model.rows.count < 2)
			}
			if let place = row.place, let change = preview?.change {
				let (before, after) = (model.format.amount(change.before), model.format.amount(change.after))
				Text(SplitWords.change(toBudget: isToBudget, before: before, after: after))
					.font(.figures(.body))
					.foregroundStyle(.textSecondary)
					.rowFigureChange(change.after)
					.accessibilityLabel(SplitWords.spoken(isShort: model.isShort, place: model.name(of: place), amount: model.format.currency(preview?.amount ?? 0), before: before, after: after))
				if let warning = model.warning(for: row) {
					SplitWarning(text: warning)
						.accessibilityIdentifier("split.warning.\(position)")
						.revealsInDialog("split.warning.\(row.id)")
				}
			}
			if let problem = row.field?.problem { ProblemNote(text: problem) }
		}
		.padding(.horizontal, Spacing.s4)
		.padding(.vertical, Spacing.s2)
		.frame(minHeight: Size.row)
	}

	private var position: Int {
		model.rows.firstIndex { $0.id == row.id } ?? 0
	}

	@ViewBuilder private var amount: some View {
		if let field = row.field {
			AmountTextField(field: field, takesFocus: takesFocus, hasProblem: !field.text.isEmpty && (model.split?.unassigned ?? 0) < 0, label: row.place.map(model.name(of:)) ?? SplitWords.choosePlace) { exit in
				switch exit {
				case .next where NSApp.currentEvent?.keyCode == 36:
					addRow()
				case .next, .done: NSApp.keyWindow?.selectNextKeyView(nil)
				case .previous: NSApp.keyWindow?.selectPreviousKeyView(nil)
				case .cancel: NSApp.keyWindow?.makeFirstResponder(nil)
				}
			}
			.frame(width: 140)
		} else {
			HStack(spacing: Spacing.s2) {
				if model.rows.count > 1 {
					Text(SplitWords.theRest).foregroundStyle(.textSecondary)
				}
				Text(model.format.amount(preview?.amount ?? 0))
					.font(.figures(.body, weight: .semibold))
					.rowFigureChange(preview?.amount ?? 0)
					.accessibilityIdentifier("split.rest")
			}
		}
	}
}

/// To Budget and the envelopes a split can use. A long list opens with search.
private struct PlacePicker: View {
	static let searchesFrom = 21
	let title: String
	let place: BudgetPlace?
	let name: String
	let envelopes: [EnvelopeRow]
	var offersToBudget = true
	let choose: (BudgetPlace) -> Void
	@State private var isOpen = false
	@State private var search = ""
	@State private var hovered: BudgetPlace?

	var body: some View {
		if envelopes.count + (offersToBudget ? 1 : 0) < Self.searchesFrom {
			Picker(title, selection: Binding(get: { place }, set: { if let chosen = $0 { choose(chosen) } })) {
				if place == nil { Text(SplitWords.choosePlace).tag(BudgetPlace?.none) }
				if offersToBudget { Text(SplitWords.toBudget).tag(BudgetPlace?.some(BudgetPlace(categoryId: nil))) }
				ForEach(envelopes, id: \.id) { envelope in
					Text(envelope.name).tag(BudgetPlace?.some(BudgetPlace(categoryId: envelope.id)))
				}
			}
			.formPicker(upTo: 280)
			.help(name)
		} else {
			Button {
				isOpen = true
			} label: {
				HStack(spacing: Spacing.s2) {
					Text(place == nil ? SplitWords.choosePlace : name)
						.lineLimit(1)
						.frame(idealWidth: 280, maxWidth: .infinity, alignment: .leading)
					Image(systemName: "chevron.up.chevron.down").imageScale(.small)
				}
				.padding(.horizontal, Spacing.s2)
				.frame(height: Size.controlSmall)
				.background(.surfaceHover, in: .capsule)
				.contentShape(.capsule)
			}
			.buttonStyle(.plain)
			.formPicker(upTo: 280)
			.help(name)
			.accessibilityValue(name)
			.veritasPopover(isPresented: $isOpen, arrowEdge: .bottom) { list }
		}
	}

	private var list: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			SearchField(SplitWords.searchPlaces, text: $search, identifier: "split.search")
			let found = envelopes.filter { matches($0.name) }
			let findsToBudget = offersToBudget && matches(SplitWords.toBudget)
			ScrollView {
				LazyVStack(alignment: .leading, spacing: 0) {
					if findsToBudget { choice(SplitWords.toBudget, BudgetPlace(categoryId: nil)) }
					ForEach(found, id: \.id) { choice($0.name, BudgetPlace(categoryId: $0.id)) }
				}
			}
			.overlay {
				if found.isEmpty, !findsToBudget {
					EmptyState(SplitWords.noPlaceMatches, symbol: "magnifyingglass") {
						Button("Clear Search") { search = "" }.buttonStyle(.secondary)
					}
				}
			}
			.frame(height: 280)
		}
		.padding(Spacing.s3)
		.frame(width: 280)
	}

	private func matches(_ name: String) -> Bool {
		search.isEmpty || name.localizedStandardContains(search)
	}

	private func choice(_ name: String, _ place: BudgetPlace) -> some View {
		Button {
			choose(place)
			isOpen = false
			search = ""
		} label: {
			HStack {
				Text(name).lineLimit(1)
				Spacer(minLength: Spacing.s2)
				if place == self.place { Image(systemName: "checkmark").foregroundStyle(.accent) }
			}
			.padding(.horizontal, Spacing.s2)
			.frame(minHeight: Size.controlSmall)
			.background(hovered == place ? Color.surfaceHover : .clear, in: .rect(cornerRadius: Radius.field))
			.contentShape(.rect)
		}
		.buttonStyle(.plain)
		.onHover { hovered = $0 ? place : (hovered == place ? nil : hovered) }
		.help(name)
	}
}

/// Archived envelopes whose balance isn't zero, under the budget (TB-13.15).
struct ArchivedBalances: View {
	let screen: BudgetScreenModel
	let close: (ArchivedBalance) -> Void

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			SectionHeader(SplitWords.archivedTitle, subtitle: SplitWords.archivedNote)
				.padding(.leading, Spacing.s1)
			GroupedRows {
				ForEach(Array(screen.archivedBalances.enumerated()), id: \.element.categoryId) { index, held in
					if index > 0 { Divider().padding(.leading, Spacing.s4) }
					HStack(spacing: Spacing.s3) {
						Text(held.name).lineLimit(1).help(held.name)
						Spacer(minLength: Spacing.s4)
						AvailableLabel(amount: held.available, tone: held.available < 0 ? .overspent : .available, format: screen.format)
						Button(SplitWords.closeRow) { close(held) }
							.buttonStyle(.ghost)
							.disabled(screen.isReadOnly)
							.accessibilityIdentifier("archived.\(held.categoryId).close")
					}
					.padding(.horizontal, Spacing.s4)
					.frame(minHeight: Size.row)
				}
			}
		}
		.padding(.top, Spacing.s6)
		.containerIdentifier("budget.archivedBalances")
	}
}
