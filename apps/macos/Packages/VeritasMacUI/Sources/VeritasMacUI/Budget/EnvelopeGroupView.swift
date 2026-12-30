import AppKit
import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

struct EnvelopeGroupView: View {
	let group: EnvelopeGroup
	let screen: BudgetScreenModel
	let workspace: WorkspaceModel
	let dense: Bool
	/// Several months side by side, or none for the single-month screen.
	var months: [Month] = []
	@State private var isAdding = false
	@State private var isRenaming = false
	@State private var isEditingNote = false
	@State private var isHovered = false
	@State private var isOnScreen = false

	var body: some View {
		VStack(alignment: .leading, spacing: 0) {
			head
			.frame(height: dense ? Size.rowDense : isLedger ? MonthsLayout.row : 30)
			.opacity(group.hidden ? 0.5 : 1)
			.background(isLedger ? AnyShapeStyle(.surfaceHover) : AnyShapeStyle(.clear))
			.contentShape(.rect)
			.onHover { isHovered = $0 }
			.onTapGesture { toggle(all: NSEvent.modifierFlags.contains(.option)) }
			.onScrollVisibilityChange { isOnScreen = $0 }
			// A popover can't open from a head scrolled out of view, so the request
			// waits for the page to scroll this group in.
			.onChange(of: screen.newEnvelopeRequest == group.id && isOnScreen, initial: true) { _, ready in
				guard ready else { return }
				screen.newEnvelopeRequest = nil
				isAdding = true
			}
			.veritasPopover(isPresented: $isAdding, arrowEdge: .bottom) {
				NamePrompt(title: "New envelope in \(group.name)", action: "Add Envelope", close: { isAdding = false }) { name in
					await screen.createEnvelope(in: group.id, named: name)
				}
			}
			.veritasPopover(isPresented: $isEditingNote, arrowEdge: .bottom) {
				GroupNotePopover(screen: screen, group: group, close: { isEditingNote = false })
			}
			.veritasPopover(isPresented: $isRenaming, arrowEdge: .bottom) {
				NamePrompt(title: "Rename group", action: "Rename", name: group.name, close: { isRenaming = false }) { name in
					await screen.renameGroup(group.id, to: name)
				}
			}
			.draggable(BudgetDrag.group(group.id)) {
				Text(group.name).font(.text(.body, weight: .semibold)).padding(Spacing.s2)
			}
			.dropDestination(for: String.self) { items, _ in
				guard let item = items.first.flatMap(BudgetDrag.parse) else { return false }
				Task {
					if item.isGroup {
						await screen.moveGroup(item.id, before: group.id)
					} else {
						await screen.moveEnvelope(item.id, to: group.id, before: group.envelopes.first?.id)
					}
				}
				return true
			}
			.accessibilityElement(children: .contain)
			// After the element is made, or VO-Shift-M can't open it.
			.contextMenu { groupMenu }
			.accessibilityLabel(spokenHead)
			.accessibilityAddTraits([.isHeader, .isButton])
			.accessibilityValue((isCollapsed ? "Collapsed" : "Expanded") + (group.note.map { ". Note: " + $0 } ?? ""))
			.accessibilityAction { toggle(all: false) }
			.accessibilityIdentifier("group.\(group.id)")
			if !isCollapsed {
				if isLedger {
					rows
				} else {
					GroupedRows { rows }
				}
			}
		}
		.padding(.bottom, isLedger ? 0 : Spacing.s5)
	}

	private var isCollapsed: Bool { screen.isCollapsed(group.id) }

	/// The head's figures as they read on screen, so the ⋯ menu can stay its own element.
	private var spokenHead: String {
		guard !isMultiMonth else { return group.name }
		let figures = group.isIncome
			? [group.spent]
			: [group.budgeted] + (showsSpent ? [-group.spent] : []) + [group.available]
		return ([group.name] + figures.map(screen.format.amount)).joined(separator: ", ")
	}
	private var isMultiMonth: Bool { months.count > 1 }
	/// Dense and multi-month draw one table, with group heads as bands inside it.
	private var isLedger: Bool { dense || isMultiMonth }
	@Environment(\.showsSpentColumn) private var showsSpent

	private var title: some View {
		HStack(spacing: Spacing.s2) {
			Image(systemName: "chevron.down")
				.imageScale(.small)
				.font(.text(.caption, weight: .semibold))
				.foregroundStyle(.textTertiary)
				.rotationEffect(.degrees(isCollapsed ? -90 : 0))
				.motion(.fast, value: isCollapsed)
				.frame(width: 10)
			Text(group.name)
				.font(.text(.body, weight: .semibold))
				.lineLimit(1)
			if let note = group.note {
				NoteIndicator(note: note) { if !screen.isReadOnly { isEditingNote = true } }
			}
			Spacer(minLength: 0)
			// A group's name is often long, so the menu takes no room until it shows.
			if isHovered {
				MoreMenu("More for \(group.name)", identifier: "group.\(group.id).more") { groupMenu }
			}
		}
	}

	@ViewBuilder private var head: some View {
		if isMultiMonth {
			MonthsGrid(months: months) {
				title
			} cell: { month in
				MonthFigures(shares: MonthsLayout.shares(showsSpent: showsSpent)) {
					if let figures = screen.group(group.id, in: month) {
						if figures.isIncome {
							Color.clear.frame(width: 0, height: 0)
							if showsSpent { Color.clear.frame(width: 0, height: 0) }
						} else {
							figure(figures.budgeted)
							if showsSpent {
								figure(-figures.spent)
							}
						}
						figure(figures.isIncome ? figures.spent : figures.available)
					}
				}
				.lineLimit(1)
				.padding(.horizontal, Spacing.s2)
			}
		} else {
			EnvelopeGrid(dense: dense, nameSpansBar: true) {
				title
			} bar: {
				Color.clear
			} budgeted: {
				if !group.isIncome { figure(group.budgeted) }
			} spent: {
				if !group.isIncome { figure(-group.spent) }
			} available: {
				figure(group.isIncome ? group.spent : group.available)
			}
		}
	}

	@ViewBuilder private var groupMenu: some View {
		Button(isCollapsed ? "Expand Group" : "Collapse Group") { toggle(all: false) }
		Button(isCollapsed ? "Expand All Groups" : "Collapse All Groups") { toggle(all: true) }
		Divider()
		Group {
			if !group.isIncome {
				Button("New Envelope…") { isAdding = true }
			}
			Button(group.note == nil ? "Add Note…" : "Edit Note…") { isEditingNote = true }
			Button("Rename Group…") { isRenaming = true }
			Button(group.hidden ? "Show Group" : "Hide Group") { Task { await screen.setGroupHidden(group.id, !group.hidden) } }
		}
		.disabled(screen.isReadOnly)
	}

	private func toggle(all: Bool) {
		Task { await screen.toggleGroup(group.id, all: all) }
	}

	/// Dense is one ledger, as in the mockup: group heads are bands inside it.
	@ViewBuilder private var rows: some View {
		ForEach(group.envelopes, id: \.id) { envelope in
			if isLedger { Divider() }
			EnvelopeRowView(envelope: envelope, isIncome: group.isIncome, screen: screen, workspace: workspace, dense: dense, groupID: group.id, months: months)
			if !isLedger, envelope.id != group.envelopes.last?.id {
				Divider().padding(.leading, Spacing.s4)
			}
		}
	}

	private func figure(_ amount: Int64) -> some View {
		Text(screen.format.amount(amount))
			.font(.figures(.body, weight: .semibold))
			.rowFigureChange(amount)
			.foregroundStyle(.textSecondary)
	}
}
