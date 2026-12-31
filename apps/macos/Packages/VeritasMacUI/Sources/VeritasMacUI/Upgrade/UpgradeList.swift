import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Everything an import can set up, already chosen (docs/finance/migration.md MIG-1.3). It's the last page of
/// onboarding, and Budget › Upgrade to Veritas Features… shows it in a dialog.
struct UpgradeList: View {
	@Bindable var model: UpgradeModel
	let format: MoneyFormat
	/// The dialog's extras: what's already set up, and what the person asked not to see again.
	var isDialog = false
	/// The key of the bill whose icon is being picked.
	@State private var pickingIcon: String?
	@Environment(\.stepReveal) private var reveal

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s5) {
			if isDialog, model.visible.isEmpty {
				Text(UpgradeWords.nothing)
					.foregroundStyle(.textSecondary)
					.accessibilityIdentifier("upgrade.nothing")
			}
			ForEach(model.groups) { group in
				UpgradeSection(title: UpgradeWords.group(group, filings: model.billFilings), line: line(group), notice: group == .goals ? model.oldScaleNotice : nil) {
					UpgradeCard(rows: rows(group)) { row($0, in: group) }
				}
			}
			if isDialog {
				if !model.applied.isEmpty {
					UpgradeSection(title: UpgradeWords.alreadySetUp) {
						UpgradeCard(rows: model.applied.map(AppliedRow.init)) { applied($0.item) }
						ForEach(model.revertNotes, id: \.self) { ProblemNote(text: $0) }
					}
				}
				if model.hasDismissed {
					Toggle(UpgradeWords.showDismissed, isOn: $model.showsDismissed)
						.toggleStyle(.checkbox).veritasToggle()
						.accessibilityIdentifier("upgrade.showDismissed")
				}
			}
		}
		.font(.text(.body))
		.disabled(model.isApplying)
		.takeover(isPresented: Binding(get: { pickingIcon != nil }, set: { if !$0 { pickingIcon = nil } }), size: .medium) {
			if let bill = model.visible.first(where: { $0.key == pickingIcon }) {
				IconPicker(name: tileName(bill, in: model), icon: model.icon(for: bill), takesPictures: false) { icon in
					model.pick(icon, for: bill)
					return nil
				}
			}
		}
		.onChange(of: model.missing) { _, missing in
			guard let missing else { return }
			// The row opens first, and then the page can go to what's in it.
			Task { reveal(MissingTargetNote.id(missing)) }
			AccessibilityNotification.Announcement(UpgradeWords.needsTarget).post()
		}
	}

	private enum Row: Identifiable {
		case suggestion(MigrationSuggestion)
		case more(Int)
		case bills
		case accounts

		var id: String {
			switch self {
			case .suggestion(let suggestion): suggestion.key
			case .more: "more"
			case .bills: UpgradeModel.billsRow
			case .accounts: UpgradeModel.accountsRow
			}
		}
	}

	private struct AppliedRow: Identifiable {
		let item: AppliedMigration
		var id: String { item.key }
	}

	private func line(_ group: UpgradeModel.Group) -> String? {
		guard group == .goals, let goal = model.rows(in: .goals).first else { return nil }
		return UpgradeWords.goalsLine(makesGroup: goal.makesGoalsGroup)
	}

	private func rows(_ group: UpgradeModel.Group) -> [Row] {
		if group == .bills { return [.bills] }
		let unsure = model.unsure(in: group)
		var rows = model.rows(in: group).map(Row.suggestion)
		if !unsure.isEmpty { rows.append(.more(unsure.count)) }
		if model.showsUnsure.contains(group) { rows += unsure.map(Row.suggestion) }
		if group == .debt, !model.accountRows.isEmpty { rows.append(.accounts) }
		return rows
	}

	@ViewBuilder private func row(_ row: Row, in group: UpgradeModel.Group) -> some View {
		switch row {
		case .suggestion(let suggestion):
			UpgradeSuggestionRow(model: model, suggestion: suggestion, format: format, canDismiss: isDialog)
		case .more(let count):
			UpgradeLine(title: UpgradeWords.more(count), identifier: "upgrade.more.\(group.rawValue)", isOpen: open($model.showsUnsure, group))
		case .bills:
			UpgradeBillsRow(model: model, canDismiss: isDialog, isOpen: open($model.opened, row.id)) { pickingIcon = $0.key }
		case .accounts:
			let isOpen = open($model.opened, row.id)
			UpgradeLine(title: UpgradeWords.accounts, detail: UpgradeWords.accountCount(model.accountRows.count), identifier: "upgrade.accounts", isOpen: isOpen)
			if isOpen.wrappedValue {
				ForEach(model.accountRows, id: \.detected.accountId) { UpgradeAccountRow(model: model, row: $0, format: format) }
				Color.clear.frame(height: Spacing.s1)
			}
		}
	}

	private func applied(_ item: AppliedMigration) -> some View {
		HStack(spacing: Spacing.s3) {
			VStack(alignment: .leading, spacing: Spacing.s0) {
				if let name = item.shownName { Text(name).font(.text(.body, weight: .semibold)) }
				Text(UpgradeWords.label(item)).foregroundStyle(.textSecondary)
			}
			.fixedSize(horizontal: false, vertical: true)
			.accessibilityElement(children: .combine)
			Spacer(minLength: Spacing.s2)
			if item.closed {
				Text("Closed").foregroundStyle(.textSecondary)
			} else {
				Button(UpgradeWords.revert) { Task { await model.revert(item.key) } }
					.buttonStyle(.ghost)
					.padding(.trailing, -Spacing.s2)
					.accessibilityLabel("\(UpgradeWords.revert) \(item.shownName ?? UpgradeWords.label(item))")
					.accessibilityIdentifier("upgrade.revert.\(item.key)")
			}
		}
		.padding(.horizontal, Spacing.s4)
		.padding(.vertical, UpgradeLayout.rowPadding)
	}
}

/// Measurements from design/layouts.md §2 that aren't tokens.
enum UpgradeLayout {
	static let rowPadding: CGFloat = 10
	static let checkbox: CGFloat = 16
	/// Where an opened row's facts start, under its name.
	static let indent = Spacing.s4 + checkbox + Spacing.s3
	static let target: CGFloat = 104
	static let billName: CGFloat = 320
}

@MainActor private func open<Value: Hashable>(_ opened: Binding<Set<Value>>, _ value: Value) -> Binding<Bool> {
	Binding {
		opened.wrappedValue.contains(value)
	} set: { isOpen in
		Motion.perform(isOpen ? .settle : .leave) {
			if isOpen { opened.wrappedValue.insert(value) } else { opened.wrappedValue.remove(value) }
		}
	}
}

// MARK: The pieces

private struct UpgradeSection<Content: View>: View {
	let title: String
	var line: String?
	var notice: String?
	@ViewBuilder let content: Content

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			VStack(alignment: .leading, spacing: Spacing.s0) {
				Text(title)
					.font(.text(.heading, weight: .semibold))
					.accessibilityAddTraits(.isHeader)
				if let line { Text(line).foregroundStyle(.textSecondary) }
				if let notice {
					Text(notice)
						.font(.text(.caption))
						.foregroundStyle(.textSecondary)
						.accessibilityIdentifier("oldScaleNotice")
				}
			}
			.fixedSize(horizontal: false, vertical: true)
			content
		}
	}
}

private struct UpgradeCard<Row: Identifiable, Content: View>: View {
	let rows: [Row]
	@ViewBuilder let content: (Row) -> Content

	var body: some View {
		VStack(alignment: .leading, spacing: 0) {
			ForEach(rows) { row in
				VStack(alignment: .leading, spacing: 0) { content(row) }
					.overlay(alignment: .top) {
						if row.id != rows.first?.id {
							Rectangle().fill(Color.separator).frame(height: 1).padding(.horizontal, 1).accessibilityHidden(true)
						}
					}
					.motionTransition(.fade)
			}
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.cardSurface()
	}
}

private struct UpgradeChevron: View {
	let isOpen: Bool

	var body: some View {
		Image(systemName: "chevron.right")
			.imageScale(.small)
			.rotationEffect(.degrees(isOpen ? 90 : 0))
			.accessibilityHidden(true)
	}
}

/// "2 more to check" and "What each account is".
private struct UpgradeLine: View {
	let title: String
	var detail: String?
	let identifier: String
	@Binding var isOpen: Bool

	var body: some View {
		Button { isOpen.toggle() } label: {
			HStack(spacing: Spacing.s2) {
				Text(title).fontWeight(.medium)
				Spacer(minLength: Spacing.s2)
				if let detail { Text(detail).foregroundStyle(.textSecondary) }
				UpgradeChevron(isOpen: isOpen)
			}
			.foregroundStyle(.accent)
			.padding(.horizontal, Spacing.s4)
			.frame(minHeight: Size.row)
			.contentShape(.rect)
		}
		.buttonStyle(.plain)
		.accessibilityLabel([title, detail].compactMap(\.self).joined(separator: ", "))
		.accessibilityValue(isOpen ? "Expanded" : "Collapsed")
		.accessibilityIdentifier(identifier)
	}
}

/// A row's box, its name and what it changes. The box alone turns it on or off, and the rest opens it.
private struct UpgradeRow<Box: View, Details: View>: View {
	let name: String
	let lines: [String]
	let identifier: String
	@Binding var isOpen: Bool
	var problem: String?
	@ViewBuilder let box: Box
	@ViewBuilder let details: Details

	var body: some View {
		VStack(alignment: .leading, spacing: 0) {
			HStack(alignment: .top, spacing: Spacing.s3) {
				box
					.labelsHidden()
					.toggleStyle(.checkbox).veritasToggle()
					.frame(width: UpgradeLayout.checkbox)
				Button { isOpen.toggle() } label: {
					HStack(alignment: .top, spacing: Spacing.s3) {
						VStack(alignment: .leading, spacing: Spacing.s0) {
							Text(name).font(.text(.body, weight: .semibold))
							ForEach(lines, id: \.self) { Text($0).foregroundStyle(.textSecondary) }
							if let problem { ProblemNote(text: problem) }
						}
						.multilineTextAlignment(.leading)
						.fixedSize(horizontal: false, vertical: true)
						.frame(maxWidth: .infinity, alignment: .leading)
						UpgradeChevron(isOpen: isOpen)
							.foregroundStyle(.textSecondary)
							.padding(.top, Spacing.s0)
					}
					.contentShape(.rect)
				}
				.buttonStyle(.plain)
				.accessibilityLabel(UpgradeWords.details(for: name))
				.accessibilityValue(isOpen ? "Expanded" : "Collapsed")
				.accessibilityIdentifier(identifier)
			}
			.padding(.horizontal, Spacing.s4)
			.padding(.vertical, UpgradeLayout.rowPadding)
			if isOpen {
				VStack(alignment: .leading, spacing: Spacing.s3) { details }
					.padding(.leading, UpgradeLayout.indent)
					.padding(.trailing, Spacing.s4)
					.padding(.bottom, Spacing.s3)
					.motionTransition(.fade)
			}
		}
	}
}

private struct UpgradeFacts: View {
	let facts: [(label: String, lines: [String])]

	var body: some View {
		Grid(alignment: .topLeading, horizontalSpacing: Spacing.s3, verticalSpacing: Spacing.s1) {
			ForEach(facts, id: \.label) { fact in
				if !fact.lines.isEmpty {
					GridRow {
						Text(fact.label).foregroundStyle(.textSecondary)
						VStack(alignment: .leading, spacing: Spacing.s1) {
							ForEach(fact.lines, id: \.self) { Text($0) }
						}
						.fixedSize(horizontal: false, vertical: true)
						.frame(maxWidth: .infinity, alignment: .leading)
					}
					.accessibilityElement(children: .combine)
				}
			}
		}
	}
}

private struct UpgradeDismissButton: View {
	let model: UpgradeModel
	let suggestion: MigrationSuggestion

	var body: some View {
		Button(suggestion.dismissed ? UpgradeWords.suggestAgain : UpgradeWords.dismiss) {
			Task { await model.setDismissed(suggestion, !suggestion.dismissed) }
		}
		.buttonStyle(.accentLink)
		.accessibilityIdentifier("upgrade.dismiss.\(suggestion.key)")
	}
}

/// What a schedule's tile is for, which is never blank.
@MainActor private func tileName(_ bill: MigrationSuggestion, in model: UpgradeModel) -> String {
	let name = model.displayName(for: bill)
	return name.isEmpty ? bill.shownName : name
}

@MainActor private func isChecked(_ suggestion: MigrationSuggestion, in model: UpgradeModel) -> Binding<Bool> {
	Binding(get: { model.ticked.contains(suggestion.key) }, set: { model.check(suggestion, $0) })
}

// MARK: Goals, debt and savings, and reports

private struct UpgradeSuggestionRow: View {
	@Bindable var model: UpgradeModel
	let suggestion: MigrationSuggestion
	let format: MoneyFormat
	let canDismiss: Bool

	var body: some View {
		let isOn = isChecked(suggestion, in: model)
		UpgradeRow(
			name: suggestion.subjectName, lines: lines, identifier: "upgrade.open.\(suggestion.key)", isOpen: open($model.opened, suggestion.key),
			problem: isOn.wrappedValue ? nil : model.blockedReason(suggestion)
		) {
			Toggle(([suggestion.subjectName] + lines).joined(separator: ", "), isOn: isOn)
				.disabled(!model.isTickable(suggestion) && !isOn.wrappedValue)
				.accessibilityIdentifier("upgrade.tick.\(suggestion.key)")
		} details: {
			UpgradeFacts(facts: facts)
			switch suggestion.conversion {
			case .goal: UpgradeGoalFields(model: model, suggestion: suggestion, format: format)
			case .kind: kind
			case .report, .bill: EmptyView()
			}
			if canDismiss { UpgradeDismissButton(model: model, suggestion: suggestion) }
		}
	}

	/// MIG-2.4: every change to a figure, with the row still closed.
	private var lines: [String] {
		switch suggestion.conversion {
		case .goal:
			[
				UpgradeWords.goal(target: model.amounts[suggestion.key], by: model.dates[suggestion.key].map { CivilDate.text($0) }, format: format),
				suggestion.hiddenGoalsGroup.map(UpgradeWords.goalsHidden)
			].compactMap(\.self)
		case .kind: suggestion.kindChange.map { [UpgradeWords.kindChange($0, format: format)] }?.filter { !$0.isEmpty } ?? []
		case .report: [UpgradeWords.report(fixedDates: suggestion.fixedDates)]
		case .bill: []
		}
	}

	private var facts: [(label: String, lines: [String])] {
		[
			(UpgradeWords.foundIn, [suggestion.foundIn]),
			(UpgradeWords.why, UpgradeWords.why(suggestion, format: format)),
			(UpgradeWords.whatChanges, changes)
		]
	}

	private var changes: [String] {
		switch suggestion.conversion {
		case .goal: [UpgradeWords.goalChange(model.amounts[suggestion.key] == nil ? nil : suggestion.goalPreview, format: format)]
		case .report: [UpgradeWords.reportChange]
		case .kind, .bill: []
		}
	}

	@ViewBuilder private var kind: some View {
		if let month = suggestion.effects.first?.month {
			VStack(alignment: .leading, spacing: Spacing.s1) {
				Text(UpgradeWords.effects(in: month))
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
				Grid(alignment: .leading, horizontalSpacing: Spacing.s2, verticalSpacing: Spacing.s1) {
					ForEach(suggestion.effects, id: \.report) { effect in
						GridRow {
							Text(effect.report).padding(.trailing, Spacing.s2)
							BeforeFigure(format.amount(effect.before)).gridColumnAlignment(.trailing)
							ChangeArrow()
							AfterFigure(format.amount(effect.after)).gridColumnAlignment(.trailing)
						}
						.accessibilityElement(children: .ignore)
						.accessibilityLabel("\(effect.report), \(UpgradeWords.figures(effect, format: format))")
					}
				}
			}
		}
		HStack(spacing: Spacing.s2) {
			Text(UpgradeWords.countAs)
			Picker(UpgradeWords.countAs, selection: Binding(get: { model.kind(for: suggestion) }, set: { kind in Task { await model.choose(kind, for: suggestion) } })) {
				ForEach([CategoryKind.debtPrincipal, .savings], id: \.self) { Text(UpgradeWords.kindTitle($0)).tag($0) }
			}
			.segmentedChoice()
			.accessibilityIdentifier("upgrade.kind.\(suggestion.key)")
		}
	}
}

private struct UpgradeGoalFields: View {
	@Bindable var model: UpgradeModel
	let suggestion: MigrationSuggestion
	let format: MoneyFormat

	private var key: String { suggestion.key }

	var body: some View {
		if let field = model.targets[key] {
			let stopped = model.missing?.key == key ? model.missing : nil
			VStack(alignment: .leading, spacing: Spacing.s2) {
				WrapRow(spacing: Spacing.s2) {
					HStack(spacing: Spacing.s2) {
						Text(UpgradeWords.target)
						// A new field takes the keys as it appears, which is how the button puts the cursor here.
						AmountTextField(field: field, takesFocus: stopped != nil, hasProblem: model.needsTarget(key), label: "\(suggestion.subjectName), target")
							.id(stopped)
							.frame(width: UpgradeLayout.target)
							.accessibilityIdentifier("upgrade.target.\(key)")
						date
					}
					.fixedSize()
					if let now = suggestion.availableNow {
						Text(UpgradeWords.holdsNow(now, format: format))
							.foregroundStyle(.textSecondary)
							.frame(minHeight: Size.controlSmall)
					}
				}
				if let problem = field.problem {
					ProblemNote(text: problem)
						.id(stopped.map(MissingTargetNote.id))
				} else if let stopped, model.needsTarget(key) {
					MissingTargetNote(missing: stopped)
				}
				if !suggestion.targetInActual {
					Toggle(UpgradeWords.exportsTarget, isOn: Binding(
						get: { model.writesNoteInActual.contains(key) },
						set: { if $0 { model.writesNoteInActual.insert(key) } else { model.writesNoteInActual.remove(key) } }
					))
					.toggleStyle(.checkbox).veritasToggle()
					.accessibilityIdentifier("upgrade.noteInActual.\(key)")
				}
			}
			.onChange(of: field.text) { model.targetTyped(key) }
		}
	}

	@ViewBuilder private var date: some View {
		Toggle(UpgradeWords.by, isOn: Binding(get: { model.dates[key] != nil }, set: { on in
			Task { await model.setDate(on ? AppClock.shared.now : nil, for: key) }
		}))
		.toggleStyle(.checkbox).veritasToggle()
		.accessibilityLabel("Target date")
		.accessibilityIdentifier("upgrade.hasDate.\(key)")
		if let date = model.dates[key] {
			DatePicker("Target date", selection: Binding(get: { date }, set: { date in Task { await model.setDate(date, for: key) } }), displayedComponents: .date)
				.veritasDatePicker()
				.labelsHidden()
				.accessibilityIdentifier("upgrade.date.\(key)")
		}
	}
}

private struct MissingTargetNote: View {
	let missing: UpgradeModel.MissingTarget

	static func id(_ missing: UpgradeModel.MissingTarget) -> String { "upgrade.missing.\(missing.hashValue)" }

	var body: some View {
		ProblemNote(text: UpgradeWords.needsTarget)
			.accessibilityIdentifier("upgrade.missing")
			.revealsInDialog(Self.id(missing))
	}
}

// MARK: Bills

private struct UpgradeBillsRow: View {
	@Bindable var model: UpgradeModel
	let canDismiss: Bool
	@Binding var isOpen: Bool
	let pickIcon: (MigrationSuggestion) -> Void

	private struct Box: Identifiable {
		let id: String
		let isOn: Binding<Bool>
	}

	var body: some View {
		let bills = model.rows(in: .bills)
		let counts = model.billCounts
		let line = UpgradeWords.bills(counts.kinds, icons: counts.icons, names: counts.names)
		UpgradeRow(name: line, lines: [], identifier: "upgrade.open.\(UpgradeModel.billsRow)", isOpen: $isOpen) {
			Toggle(sources: bills.map { Box(id: $0.key, isOn: isChecked($0, in: model)) }, isOn: \.isOn) { Text(line) }
				.accessibilityIdentifier("upgrade.tick.\(UpgradeModel.billsRow)")
		} details: {
			ForEach(bills, id: \.key) { bill($0) }
			Text(UpgradeWords.billExports)
				.font(.text(.caption))
				.foregroundStyle(.textSecondary)
				.fixedSize(horizontal: false, vertical: true)
		}
	}

	private func bill(_ bill: MigrationSuggestion) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s1) {
			HStack(spacing: Spacing.s2) {
				Toggle(bill.shownName, isOn: isChecked(bill, in: model))
					.labelsHidden()
					.toggleStyle(.checkbox).veritasToggle()
					.accessibilityIdentifier("upgrade.tick.\(bill.key)")
				TextField("Name", text: Binding(get: { model.displayName(for: bill) }, set: { model.displayNames[bill.key] = $0 }), prompt: Text(bill.shownName))
					.labelsHidden()
					.veritasField()
					.frame(maxWidth: UpgradeLayout.billName)
					.help(model.displayName(for: bill))
					.accessibilityLabel("\(bill.shownName), name")
					.accessibilityIdentifier("upgrade.billName.\(bill.key)")
				IconTileButton(icon: model.icon(for: bill), name: tileName(bill, in: model), identifier: "upgrade.billIcon.\(bill.key)") { pickIcon(bill) }
			}
			VStack(alignment: .leading, spacing: Spacing.s0) {
				ForEach(bill.signals, id: \.code) { Text($0.text).foregroundStyle(.textSecondary) }
				if canDismiss { UpgradeDismissButton(model: model, suggestion: bill) }
			}
			.font(.text(.caption))
			.fixedSize(horizontal: false, vertical: true)
			.padding(.leading, UpgradeLayout.checkbox + Spacing.s2)
		}
	}
}

// MARK: What each account is

/// MIG-11.1: one open account with its type and a picker.
private struct UpgradeAccountRow: View {
	let model: UpgradeModel
	let row: MigrationAccount
	let format: MoneyFormat

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s0) {
			HStack(spacing: Spacing.s3) {
				VStack(alignment: .leading, spacing: Spacing.s0) {
					Text(row.chosen.name)
						.fixedSize(horizontal: false, vertical: true)
					Text(format.currency(row.chosen.balance))
						.font(.figures(.body))
						.foregroundStyle(.textSecondary)
						.fixedSize()
				}
				.frame(maxWidth: .infinity, alignment: .leading)
				Picker(row.chosen.name, selection: Binding(get: { row.chosen.label }, set: { code in
					if let choice = row.chosen.choices.first(where: { $0.code == code }) { Task { await model.choose(choice, for: row) } }
				})) {
					if row.chosen.label == nil { Text(row.chosen.headline).tag(String?.none) }
					ForEach(row.chosen.choiceGroups) { group in
						Section(group.title) {
							ForEach(group.choices, id: \.code) { choice in Text(choice.title).tag(Optional(choice.code)) }
						}
					}
				}
				.labelsHidden()
				.fixedSize()
				.accessibilityIdentifier("upgrade.accountType.\(row.detected.accountId)")
			}
			ForEach(notes, id: \.self) { note in
				Text(note)
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
					.fixedSize(horizontal: false, vertical: true)
			}
		}
		.padding(.horizontal, Spacing.s4)
		.padding(.vertical, Spacing.s1)
		.padding(.bottom, Spacing.s1)
	}

	private var notes: [String] {
		let isChanged = model.pendingLabels[row.detected.accountId] != nil
		return [isChanged ? row.chosen.actualType.map(UpgradeWords.actualType) : nil, row.chosen.onBudgetLoanLine].compactMap(\.self)
	}
}
