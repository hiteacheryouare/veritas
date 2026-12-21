import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// One envelope. Clicking Budgeted, Return, or typing a digit opens the amount
/// field; an overspent envelope's available opens Cover overspending.
struct EnvelopeRowView: View {
	let envelope: EnvelopeRow
	let isIncome: Bool
	let screen: BudgetScreenModel
	let workspace: WorkspaceModel
	let dense: Bool
	let groupID: String
	@State private var isCovering = false
	@State private var isHovered = false
	@State private var isEditingNote = false
	@State private var isRenaming = false
	@State private var removal: BudgetScreenModel.Removal?
	@State private var isMovingHistory = false
	@State private var isChoosingEmoji = false
	@State private var isHoveringBudgeted = false
	@State private var snaps = 0
	@AppStorage(Celebrations.monthCoveredKey, store: AppPreferences.store) private var glowsWhenCovered = true
	@State private var goalEditor: TurnIntoGoalModel?
	@Environment(\.identities) private var identities
	@Environment(ToastCenter.self) private var toasts: ToastCenter?
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	private var isSelected: Bool { screen.selection == envelope.id }
	private var field: AmountFieldModel? { screen.editingID == envelope.id ? screen.editing : nil }

	/// The name's identifier carries the emoji, so a UI test can find it while
	/// VoiceOver reads only the name.
	static func titleIdentifier(_ id: String, emoji: String?) -> String {
		"envelope.\(id).title" + (emoji.map { ".\($0)" } ?? "")
	}

	var body: some View {
		EnvelopeGrid(dense: dense) {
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
				MoreMenu("More for \(envelope.name)", identifier: "envelope.\(envelope.id).more") { menu }
					.labelStyle(.iconOnly)
					.fixedSize()
					.opacity(isHovered || isSelected ? 1 : 0)
			}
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
		.frame(height: dense ? Size.rowDense : Size.row)
		.opacity(envelope.hidden ? 0.5 : 1)
		.onChange(of: screen.barReading(envelope.id)) { old, new in
			if glowsWhenCovered, let old, let new, BarSnap.plays(from: old, to: new) { snaps += 1 }
		}
		.background(isSelected || field != nil ? AnyShapeStyle(.accentSoft) : AnyShapeStyle(.clear))
		.motion(.fast, value: isSelected)
		.contentShape(.rect)
		.onHover { isHovered = $0 }
		.onTapGesture { screen.selection = envelope.id }
		.contextMenu { menu }
		.popover(isPresented: $isEditingNote, arrowEdge: .trailing) {
			NotePopover(screen: screen, envelope: envelope, close: { isEditingNote = false })
		}
		.popover(isPresented: $isRenaming, arrowEdge: .bottom) {
			NamePrompt(title: "Rename envelope", action: "Rename", name: envelope.name, close: { isRenaming = false }) { name in
				await screen.renameEnvelope(envelope.id, to: name)
			}
		}
		.takeoverConfirm("Delete \(envelope.name)?", isPresented: Binding(get: { removal == .delete }, set: { if !$0 { removal = nil } }), message: "It has no transactions or budget.") {
			Button("Delete", role: .destructive) {
				Task {
					if await screen.delete(envelope.id) {
						toasts?.offerUndo("Deleted \(envelope.name)", in: workspace)
					}
				}
			}
		}
		.takeoverConfirm(archiveTitle, isPresented: Binding(get: { isArchive }, set: { if !$0 { removal = nil } }), message: archiveMessage) {
			Button("Delete and Move History…", role: .destructive) { isMovingHistory = true }
				.confirmSecondary()
			Button("Archive") {
				Task {
					if await screen.archive(envelope.id) {
						toasts?.offerUndo("Archived \(envelope.name)", in: workspace)
					}
				}
			}
		}
		.takeover(isPresented: $isChoosingEmoji, size: .small) {
			CategoryEmojiSheet(model: screen.emojiEditor(for: envelope.id), name: envelope.name)
		}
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
		.accessibilityElement(children: .contain)
		.accessibilityLabel(Self.spoken(envelope, isIncome: isIncome, format: screen.format))
		.accessibilityAddTraits(isSelected ? .isSelected : [])
		.containerIdentifier("envelope.\(envelope.id)")
	}

	@ViewBuilder private var budgeted: some View {
		if let field {
			VStack(alignment: .trailing, spacing: Spacing.s0) {
				AmountTextField(field: field) { exit in
					switch exit {
					case .next: Task { await screen.commitEditing(thenMove: 1) }
					case .previous: Task { await screen.commitEditing(thenMove: -1) }
					case .done: Task { await screen.commitEditing() }
					case .cancel: screen.cancelEditing()
					}
				}
				.frame(width: 110, height: Size.control)
			}
		} else if isIncome {
			Color.clear
		} else {
			Button {
				screen.beginEditing(envelope.id)
			} label: {
				Text(screen.format.amount(envelope.budgeted))
					.font(.figures(.body))
					.rowFigureChange(envelope.budgeted)
					.foregroundStyle(envelope.budgeted == 0 ? Color(ColorToken.moneyNeutral) : Color.textPrimary)
					.frame(maxWidth: .infinity, alignment: .trailing)
					.background {
						RoundedRectangle(cornerRadius: Radius.field)
							.fill(Color.surfaceField)
							.overlay { RoundedRectangle(cornerRadius: Radius.field).strokeBorder(Color.edgeControl) }
							.padding(.horizontal, -6)
							.padding(.vertical, -3)
							.opacity(isHoveringBudgeted && !screen.isReadOnly ? 1 : 0)
					}
					.contentShape(.rect)
			}
			.buttonStyle(.plain)
			.disabled(screen.isReadOnly)
			.trackingHover { isHoveringBudgeted = $0 }
			.motion(.instant, value: isHoveringBudgeted)
			.accessibilityLabel("Budgeted \(screen.format.amount(envelope.budgeted))")
			.accessibilityIdentifier("envelope.\(envelope.id).budgeted")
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
			.buttonStyle(.plain)
			.disabled(screen.isReadOnly)
			.help("Cover overspending")
			.popover(isPresented: $isCovering, arrowEdge: .bottom) {
				CoverPopover(screen: screen, envelope: envelope, close: { isCovering = false })
			}
			.accessibilityIdentifier("envelope.\(envelope.id).cover")
		} else {
			AvailableLabel(amount: envelope.available, tone: envelope.tone.design, format: screen.format)
		}
	}

	@ViewBuilder private var menu: some View {
		if !isIncome {
			Button("Edit Budgeted Amount") { screen.beginEditing(envelope.id) }
				.disabled(screen.isReadOnly)
			if !screen.isTracking {
				if envelope.tone == .overspent {
					Button("Cover Overspending…") { isCovering = true }
						.disabled(screen.isReadOnly)
				}
				Toggle("Roll Over Overspending", isOn: Binding(get: { envelope.carryover }, set: { value in
					Task { await screen.setCarryover(envelope.id, value) }
				}))
				.disabled(screen.isReadOnly)
			}
			Divider()
		}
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
			if !isIncome, !screen.isGoal(envelope.id) {
				Button("Turn into Goal…") { goalEditor = screen.turnIntoGoalEditor(for: envelope.id) }
					.accessibilityIdentifier("envelope.turnIntoGoal")
			}
			Button(envelope.hidden ? "Show" : "Hide") { Task { await screen.setHidden(envelope.id, !envelope.hidden) } }
			if screen.hasUpgradedKind(envelope.id) {
				Button("Revert Upgrade…") { Task { await screen.revertUpgradedKind(envelope.id) } }
					.accessibilityIdentifier("envelope.revertUpgrade")
			}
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

	private var isArchive: Bool {
		if case .archive = removal { return true }
		return false
	}

	private var archiveTitle: String {
		"Archive \(envelope.name)?"
	}

	/// R-BUD-5: deleting an envelope with history archives it instead.
	private var archiveMessage: String {
		guard case .archive(let transactions, let months, _) = removal else { return "" }
		return "It has \(DeleteMovingHistorySheet.count(transactions, "transaction")) and budget in \(DeleteMovingHistorySheet.count(months, "month")). Archive hides it from the budget."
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

/// "Return sets 452.00" while the field holds an expression.
private struct EditPreview: View {
	let field: AmountFieldModel
	let format: MoneyFormat

	var body: some View {
		Group {
			if let problem = field.problem {
				ProblemNote(text: problem)
					.lineLimit(2)
			} else if let preview = field.preview {
				HStack(spacing: Spacing.s1) {
					Text("Return sets")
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
	}
}
