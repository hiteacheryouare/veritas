import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// One envelope. Clicking Budgeted, Return, or typing a digit opens the amount
/// field; an overspent envelope's available opens Cover overspending. With
/// several months on screen, each month is a cell of its own.
struct EnvelopeRowView: View {
	/// The focused month's figures. Each month's cell reads its own.
	let envelope: EnvelopeRow
	let isIncome: Bool
	let screen: BudgetScreenModel
	let workspace: WorkspaceModel
	let dense: Bool
	let groupID: String
	var months: [Month] = []
	@State private var isCovering = false
	@State private var coveringMonth: Month?
	@State private var isHovered = false
	@State private var isEditingNote = false
	@State private var isRenaming = false
	@State private var removal: BudgetScreenModel.Removal?
	@State private var isMovingHistory = false
	@State private var isChoosingEmoji = false
	/// The Budgeted figure under the pointer: its month, or the row's own with one month on screen.
	@State private var hoveredBudget: String?
	@State private var snaps = 0
	@AppStorage(Celebrations.monthCoveredKey, store: AppPreferences.store) private var glowsWhenCovered = true
	@State private var goalEditor: TurnIntoGoalModel?
	@Environment(\.identities) private var identities
	@Environment(ToastCenter.self) private var toasts: ToastCenter?
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	private var isSelected: Bool { screen.selection == envelope.id }
	private var field: AmountFieldModel? { screen.editingID == envelope.id ? screen.editing : nil }
	private var isMultiMonth: Bool { months.count > 1 }
	@Environment(\.showsDrainBar) private var showsBar
	@Environment(\.showsSpentColumn) private var showsSpent

	/// The name's identifier carries the emoji, so a UI test can find it while
	/// VoiceOver reads only the name.
	static func titleIdentifier(_ id: String, emoji: String?) -> String {
		"envelope.\(id).title" + (emoji.map { ".\($0)" } ?? "")
	}

	var body: some View {
		presentations(
			grid
				.frame(height: dense ? Size.rowDense : isMultiMonth ? MonthsLayout.row : Size.row)
				.opacity(envelope.hidden ? 0.5 : 1)
				.onChange(of: screen.barReading(envelope.id)) { old, new in
					if glowsWhenCovered, let old, let new, BarSnap.plays(from: old, to: new) { snaps += 1 }
				}
				.background(!isMultiMonth && (isSelected || field != nil) ? AnyShapeStyle(.accentSoft) : AnyShapeStyle(.clear))
				.motion(.fast, value: isSelected)
				.contentShape(.rect)
				.onHover { isHovered = $0 }
				.onTapGesture { screen.selection = envelope.id }
				.contextMenu { menu(in: isMultiMonth ? screen.month : nil) }
		)
		.accessibilityElement(children: .contain)
		.accessibilityLabel(isMultiMonth ? envelope.name : Self.spoken(envelope, isIncome: isIncome, format: screen.format))
		.accessibilityAddTraits(isSelected ? .isSelected : [])
		.containerIdentifier("envelope.\(envelope.id)")
	}

	private var name: some View {
		HStack(spacing: Spacing.s2) {
			HStack(spacing: Spacing.s2) {
				CategoryEmojiMark(emoji: identities.emoji(forCategory: envelope.id))
				Text(envelope.name)
					.lineLimit(1)
			}
			.accessibilityElement(children: .ignore)
			.accessibilityLabel(envelope.name)
			.accessibilityIdentifier(Self.titleIdentifier(envelope.id, emoji: identities.emoji(forCategory: envelope.id)))
			if let note = envelope.note {
				NoteIndicator(note: note) { if !screen.isReadOnly { isEditingNote = true } }
			}
			Spacer(minLength: 0)
			// Names are often long, so the menu takes no room until it shows.
			if isHovered || isSelected {
				MoreMenu("More for \(envelope.name)", identifier: "envelope.\(envelope.id).more") {
					menu(in: isMultiMonth ? screen.month : nil)
				}
			}
		}
	}

	@ViewBuilder private var grid: some View {
		if isMultiMonth {
			MonthsGrid(months: months) {
				name
			} cell: { month in
				monthCell(month)
			}
		} else {
			singleGrid
		}
	}

	private var singleGrid: some View {
		EnvelopeGrid(dense: dense) {
			name
		} bar: {
			if let field {
				EditPreview(field: field, format: screen.format)
			} else if !isIncome {
				DrainBar(fill: envelope.fill, tone: envelope.tone.design, snaps: snaps)
			}
		} budgeted: {
			budgeted
		} spent: {
			if !isIncome {
				Text(screen.format.amount(-envelope.spent))
					.font(.figures(.body))
					.rowFigureChange(envelope.spent)
					.foregroundStyle(envelope.spent == 0 ? Color(ColorToken.moneyNeutral) : Color.textPrimary)
			}
		} available: {
			available
		}
	}

	/// One month's Budgeted, Spent and Available, the drain bar under them.
	private func monthCell(_ month: Month) -> some View {
		let row = screen.envelope(envelope.id, in: month)
		let cellField = screen.editingMonth == month ? field : nil
		let isCellSelected = isSelected && screen.month == month
		return MonthFigures(shares: MonthsLayout.shares(showsSpent: showsSpent)) {
			if let row {
				if isIncome {
					Color.clear.frame(width: 0, height: 0)
					if showsSpent { Color.clear.frame(width: 0, height: 0) }
				} else {
					budgetedButton(row.budgeted, month: month, field: cellField)
					if showsSpent {
						spentFigure(row.spent)
					}
				}
				availableFigure(row, month: month)
			}
		}
		.lineLimit(1)
		.padding(.horizontal, Spacing.s2)
		.frame(maxHeight: .infinity)
		.background(isCellSelected || cellField != nil ? AnyShapeStyle(.accentSoft) : AnyShapeStyle(.clear))
		.overlay(alignment: .bottom) {
			if let row, !isIncome, !dense, showsBar {
				DrainBar(fill: row.fill, tone: row.tone.design, height: MonthsLayout.bar)
					.padding(.horizontal, Spacing.s2)
			}
		}
		.environment(\.shownMonth, month)
		.contentShape(.rect)
		.onTapGesture {
			screen.focus(month)
			screen.selection = envelope.id
		}
		.contextMenu { menu(in: month) }
		.accessibilityElement(children: .contain)
		.accessibilityLabel(row.map { "\(BudgetMonthsWords.monthName(month)), \(Self.spoken($0, isIncome: isIncome, format: screen.format))" } ?? "")
		.accessibilityAddTraits(isCellSelected ? .isSelected : [])
		.accessibilityIdentifier("envelope.\(envelope.id).\(month.firstDay.prefix(7))")
	}

	/// The row's popovers, dialogs and sheets, whichever grid it draws.
	private func presentations(_ content: some View) -> some View {
		content
			.veritasPopover(isPresented: $isEditingNote, arrowEdge: .trailing) {
				NotePopover(screen: screen, envelope: envelope, close: { isEditingNote = false })
			}
			.veritasPopover(isPresented: $isRenaming, arrowEdge: .bottom) {
				NamePrompt(title: "Rename envelope", action: "Rename", name: envelope.name, close: { isRenaming = false }) { name in
					await screen.renameEnvelope(envelope.id, to: name)
				}
			}
			.takeoverConfirm("Delete \(envelope.name)?", isPresented: Binding(get: { removal == .delete }, set: { if !$0 { removal = nil } }), message: "It has no transactions or budget.") {
				ConfirmButton("Delete Envelope", role: .destructive) {
					Task {
						if await screen.delete(envelope.id) {
							toasts?.offerUndo("Deleted \(envelope.name)", in: workspace)
						}
					}
				}
			}
			.takeoverConfirm(archiveTitle, isPresented: Binding(get: { isArchive }, set: { if !$0 { removal = nil } }), message: archiveMessage) {
				ConfirmButton("Delete and Move History…", role: .destructive) { isMovingHistory = true }
					.confirmSecondary()
				ConfirmButton(screen.canClose(envelope.id) ? SplitWords.closeEnvelopeItem : SplitWords.archiveItem, action: archive)
			}
			.takeover(isPresented: $isChoosingEmoji, size: .small) {
				CategoryEmojiSheet(model: screen.emojiEditor(for: envelope.id), name: envelope.name)
			}
			.takeover(item: $splitting, size: .medium) { BudgetSplit($0) }
			.takeover(item: $goalEditor, size: .medium) { TurnIntoGoalSheet(model: $0, name: envelope.name) }
			.takeover(isPresented: $isMovingHistory, size: .medium) {
				if case .archive(let transactions, let months, let taxBucket) = archivedHistory {
					DeleteMovingHistorySheet(screen: screen, envelope: envelope, transactions: transactions, budgetedMonths: months, taxBucket: taxBucket)
				}
			}
			.draggable(BudgetDrag.envelope(envelope.id)) {
				Text(envelope.name).padding(Spacing.s2)
			}
			.dropDestination(for: String.self) { items, _ in
				guard let item = items.first.flatMap(BudgetDrag.parse), !item.isGroup else { return false }
				Task { await screen.moveEnvelope(item.id, to: groupID, before: envelope.id) }
				return true
			}
	}

	@ViewBuilder private var budgeted: some View {
		if isIncome, field == nil {
			Color.clear
		} else {
			budgetedButton(envelope.budgeted, month: nil, field: field)
		}
	}

	private func amountField(_ field: AmountFieldModel) -> some View {
		AmountTextField(field: field, label: "Budgeted") { exit in
			switch exit {
			case .next: Task { await screen.commitEditing(thenMove: 1) }
			case .previous: Task { await screen.commitEditing(thenMove: -1) }
			case .done: Task { await screen.commitEditing() }
			case .cancel: screen.cancelEditing()
			}
		}
	}

	/// The Budgeted figure, a button that opens the field. `month` is `nil` with one month on screen.
	@ViewBuilder private func budgetedButton(_ amount: Int64, month: Month?, field: AmountFieldModel?) -> some View {
		if let field {
			if month == nil {
				amountField(field).frame(width: 110, height: Size.control)
			} else {
				amountField(field).frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity).frame(height: Size.controlSmall)
			}
		} else {
			Button {
				screen.beginEditing(envelope.id, in: month)
			} label: {
				Text(screen.format.amount(amount))
					.font(.figures(.body))
					.rowFigureChange(amount)
					.foregroundStyle(amount == 0 ? Color(ColorToken.moneyNeutral) : Color.textPrimary)
					.frame(maxWidth: .infinity, alignment: .trailing)
					.background {
						RoundedRectangle(cornerRadius: Radius.field)
							.fill(Color.surfaceField)
							.overlay { RoundedRectangle(cornerRadius: Radius.field).strokeBorder(Color.edgeControl) }
							.padding(.horizontal, -6)
							.padding(.vertical, -3)
							.opacity(hoveredBudget == Self.budgetKey(month) && !screen.isReadOnly ? 1 : 0)
					}
					.contentShape(.rect)
			}
			.buttonStyle(.figure)
			.disabled(screen.isReadOnly)
			.trackingHover { hovering in
				if hovering {
					hoveredBudget = Self.budgetKey(month)
				} else if hoveredBudget == Self.budgetKey(month) {
					hoveredBudget = nil
				}
			}
			.motion(.instant, value: hoveredBudget)
			.accessibilityLabel("Budgeted \(screen.format.amount(amount))")
			.accessibilityIdentifier("envelope.\(envelope.id)\(month.map { ".\($0.firstDay.prefix(7))" } ?? "").budgeted")
		}
	}

	private static func budgetKey(_ month: Month?) -> String {
		month?.firstDay ?? ""
	}

	private func spentFigure(_ spent: Int64) -> some View {
		Text(screen.format.amount(-spent))
			.font(.figures(.body))
			.rowFigureChange(spent)
			.foregroundStyle(spent == 0 ? Color(ColorToken.moneyNeutral) : Color.textPrimary)
	}

	@ViewBuilder private func availableFigure(_ row: EnvelopeRow, month: Month) -> some View {
		if isIncome {
			AvailableLabel(amount: row.spent, tone: .income, format: screen.format, showsWord: false)
		} else if row.tone == .overspent, !screen.isTracking {
			Button {
				screen.focus(month)
				coveringMonth = month
			} label: {
				AvailableLabel(amount: row.available, tone: .overspent, format: screen.format, showsWord: false)
			}
			.buttonStyle(.figure)
			.disabled(screen.isReadOnly)
			.help("Cover overspending")
			.veritasPopover(isPresented: Binding(get: { coveringMonth == month }, set: { if !$0 { coveringMonth = nil } }), arrowEdge: CoverPopover.arrowEdge) {
				CoverPopover(screen: screen, envelope: row, split: { splitting = $0 }, close: { coveringMonth = nil })
			}
			.accessibilityIdentifier("envelope.\(envelope.id).\(month.firstDay.prefix(7)).cover")
		} else {
			AvailableLabel(amount: row.available, tone: row.tone.design, format: screen.format, showsWord: false)
		}
	}

	@ViewBuilder private var available: some View {
		if isIncome {
			AvailableLabel(amount: envelope.spent, tone: .income, format: screen.format)
		} else if envelope.tone == .overspent, !screen.isTracking {
			Button {
				isCovering = true
			} label: {
				AvailableLabel(amount: envelope.available, tone: .overspent, format: screen.format)
			}
			.buttonStyle(.figure)
			.disabled(screen.isReadOnly)
			.help("Cover overspending")
			.veritasPopover(isPresented: $isCovering, arrowEdge: CoverPopover.arrowEdge) {
				CoverPopover(screen: screen, envelope: envelope, split: { splitting = $0 }, close: { isCovering = false })
			}
			.accessibilityIdentifier("envelope.\(envelope.id).cover")
		} else {
			AvailableLabel(amount: envelope.available, tone: envelope.tone.design, format: screen.format)
		}
	}

	/// The menu for one month, acting on that month and headed with its name.
	/// `nil` is the one month on screen.
	@ViewBuilder private func menu(in month: Month?) -> some View {
		if let month {
			Section(BudgetMonthsWords.monthName(month)) { monthItems(in: month) }
		} else {
			monthItems(in: nil)
		}
		envelopeMenu
	}

	@ViewBuilder private func monthItems(in month: Month?) -> some View {
		let row = month.flatMap { screen.envelope(envelope.id, in: $0) } ?? envelope
		if !isIncome {
			Button("Edit Budgeted Amount") { screen.beginEditing(envelope.id, in: month) }
				.disabled(screen.isReadOnly)
			if !screen.isTracking {
				if row.tone == .overspent {
					Button("Cover Overspending…") {
						if let month {
							screen.focus(month)
							coveringMonth = month
						} else {
							isCovering = true
						}
					}
					.disabled(screen.isReadOnly)
				}
				Toggle("Roll Over Overspending", isOn: Binding(get: { row.carryover }, set: { value in
					Task { await screen.setCarryover(envelope.id, value, in: month) }
				}))
				.disabled(screen.isReadOnly)
			}
			Divider()
		}
	}

	/// What the envelope's menu offers in every month.
	@ViewBuilder private var envelopeMenu: some View {
		// A read-only budget refuses every one of these, so none is offered.
		Group {
			Button(envelope.note == nil ? "Add Note…" : "Edit Note…") { isEditingNote = true }
			Divider()
			Button("Move Up") { Task { await screen.moveEnvelope(envelope.id, by: -1) } }
				.disabled(!screen.canMoveEnvelope(envelope.id, by: -1))
			Button("Move Down") { Task { await screen.moveEnvelope(envelope.id, by: 1) } }
				.disabled(!screen.canMoveEnvelope(envelope.id, by: 1))
			Divider()
			Button("Rename…") { isRenaming = true }
			Button("Change Emoji…") { isChoosingEmoji = true }
			Menu(TaxBuckets.submenuTitle) {
				let unknown = screen.unknownTaxBuckets.contains(envelope.id)
				if unknown {
					Text(TaxBuckets.unknownBucket)
					Divider()
				}
				// The outer nil is an unknown stored bucket, which checks nothing (TAX-10).
				Picker(TaxBuckets.submenuTitle, selection: Binding<TaxBucket??>(
					get: { unknown ? nil : .some(screen.taxBuckets[envelope.id]) },
					set: { choice in
						guard case .some(let bucket) = choice else { return }
						Task { await screen.setTaxBucket(envelope.id, bucket) }
					}
				)) {
					ForEach(TaxBuckets.all, id: \.self) { bucket in
						Text(TaxBuckets.name(bucket)).tag(TaxBucket??.some(bucket)).help(TaxBuckets.description(bucket))
					}
					Divider()
					Text(TaxBuckets.noBucket).tag(TaxBucket??.some(nil)).help(TaxBuckets.noBucketDescription)
				}
				.pickerStyle(.inline)
				.labelsHidden()
			}
			.accessibilityIdentifier("envelope.taxBucket")
			if !isIncome, !screen.isGoal(envelope.id) {
				Button("Turn into Goal…") { goalEditor = screen.turnIntoGoalEditor(for: envelope.id) }
					.accessibilityIdentifier("envelope.turnIntoGoal")
			}
			Button(envelope.hidden ? "Show" : "Hide") { Task { await screen.setHidden(envelope.id, !envelope.hidden) } }
			if screen.hasUpgradedKind(envelope.id) {
				Button("Revert Upgrade…") { Task { await screen.revertUpgradedKind(envelope.id) } }
					.accessibilityIdentifier("envelope.revertUpgrade")
			}
			Divider()
			if screen.canClose(envelope.id) {
				Button(SplitWords.closeEnvelopeItem) { splitting = screen.closer(for: envelope.id, name: envelope.name) }
					.accessibilityIdentifier("envelope.close")
			}
			Button(SplitWords.archiveItem, action: archive)
				.accessibilityIdentifier("envelope.archive")
			Button("Delete…") {
				Task {
					removal = await screen.removal(for: envelope.id)
					if case .archive = removal { archivedHistory = removal }
				}
			}
		}
		.disabled(screen.isReadOnly)
	}

	@State private var archivedHistory: BudgetScreenModel.Removal?
	@State private var splitting: BudgetSplitModel?

	private var isArchive: Bool {
		if case .archive = removal { return true }
		return false
	}

	private var archiveTitle: String {
		screen.canClose(envelope.id) ? SplitWords.hasHistoryTitle(envelope.name) : SplitWords.archiveHistoryTitle(envelope.name)
	}

	/// R-BUD-5: deleting an envelope with history archives it instead.
	private var archiveMessage: String {
		guard case .archive(let transactions, let months, _) = removal else { return "" }
		let history = [
			transactions == 0 ? nil : DeleteMovingHistorySheet.count(transactions, "transaction"),
			months == 0 ? nil : "budget in \(DeleteMovingHistorySheet.count(months, "month"))",
		].compactMap(\.self).joined(separator: " and ")
		return screen.canClose(envelope.id) ? SplitWords.hasHistory(history) : SplitWords.archiveHistory(history)
	}

	/// Archives at once when nothing is in it, and opens the close dialog otherwise.
	private func archive() {
		Task {
			switch await screen.archiveOrClose(envelope.id, name: envelope.name) {
			case .done: toasts?.offerUndo("Archived \(envelope.name)", in: workspace)
			case .needsClosing(let closer): splitting = closer
			case .failed: break
			}
		}
	}

	/// design/interaction.md: rows read as a sentence.
	static func spoken(_ envelope: EnvelopeRow, isIncome: Bool, format: MoneyFormat) -> String {
		if isIncome {
			return "\(envelope.name), received \(format.amount(envelope.spent))"
		}
		let state = switch envelope.tone {
		case .overspent: "overspent by \(format.amount(-envelope.available))"
		case .low: "low, \(format.amount(envelope.available)) left"
		case .neutral: "nothing left"
		default: "\(format.amount(envelope.available)) left"
		}
		return "\(envelope.name), budgeted \(format.amount(envelope.budgeted)), spent \(format.amount(-envelope.spent)), \(state)"
	}
}

/// "Comes to 452.00" while the field holds an expression.
struct EditPreview: View {
	let field: AmountFieldModel
	let format: MoneyFormat
	/// How long typing must stop before VoiceOver hears what the field comes to.
	static let pause: Duration = .milliseconds(700)
	static var wait: (Duration) async -> Void = { try? await Task.sleep(for: $0) }

	private struct Typed: Equatable {
		let text: String
		let preview: Int64?
	}

	static func spoken(_ preview: Int64, format: MoneyFormat) -> String {
		"Comes to \(format.amount(preview))"
	}

	var body: some View {
		Group {
			if let problem = field.problem {
				ProblemNote(text: problem)
					.lineLimit(2)
			} else if let preview = field.preview {
				HStack(spacing: Spacing.s1) {
					Text("Comes to")
						.font(.text(.caption))
						.foregroundStyle(.textSecondary)
					Text(format.amount(preview))
						.font(.figures(.body, weight: .semibold))
				}
				.accessibilityElement(children: .combine)
				.accessibilityIdentifier("budget.editPreview")
			}
		}
		.frame(maxWidth: .infinity, alignment: .trailing)
		.task(id: Typed(text: field.text, preview: field.preview)) {
			guard let preview = field.preview else { return }
			await Self.wait(Self.pause)
			guard !Task.isCancelled else { return }
			SelectionSpeech.say(Self.spoken(preview, format: format))
		}
	}
}
