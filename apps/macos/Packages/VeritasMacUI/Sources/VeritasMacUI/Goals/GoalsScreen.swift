import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Goals as cards with rings, and the archive of closed goals (R-GOAL-3, R-GOAL-5).
/// Arrow keys move between goals, Return opens the selected one, and the Goal
/// menu holds every goal action (design/interaction.md).
struct GoalsScreen: View {
	static let columns = 4

	@Bindable var workspace: WorkspaceModel
	@State private var goals: GoalsScreenModel
	@State private var isCreating = false
	@State private var closing: GoalSummary?
	@State private var retargeting: GoalSummary?
	@State private var choosingIcon: GoalSummary?
	@State private var envelopeEditor: (goal: GoalSummary, model: TurnIntoEnvelopeModel)?
	@State private var focusing: String?
	@FocusState private var hasKeyFocus: Bool
	@Environment(TakeoverCenter.self) private var takeovers: TakeoverCenter?

	/// `focusing` is a pinned goal to select once the goals have loaded.
	init(workspace: WorkspaceModel, goals: GoalsScreenModel? = nil, focusing: String? = nil) {
		self.workspace = workspace
		_focusing = State(initialValue: focusing)
		_goals = State(initialValue: goals ?? GoalsScreenModel(workspace: workspace))
	}

	var body: some View {
		page
			.loads(!goals.hasLoaded, failure: goals.failure, in: workspace) { await goals.load() }
			.overlay {
				if goals.hasLoaded, goals.failure == nil, goals.open.isEmpty, goals.archive.isEmpty {
					EmptyState(titles: DelightWords.Empty.goalsTitles, symbol: "target", message: DelightWords.Empty.goalsMessage) {
						Button("New Goal") { isCreating = true }
							.buttonStyle(.primary)
							.controlSize(.large)
							.disabled(workspace.readOnly != nil)
							.accessibilityIdentifier("goals.empty.action")
					}
					.accessibilityIdentifier("goals.empty")
				}
			}
			.focusable()
			.focusEffectDisabled()
			.focused($hasKeyFocus)
			.restoresKeyFocus($hasKeyFocus)
			.defaultFocus($hasKeyFocus, true)
			.onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
				guard takeovers?.isActive != true, press.modifiers.isDisjoint(with: BudgetKeys.chordKeys), let move = Self.move(for: press.key) else { return .ignored }
				goals.moveSelection(move, columns: Self.columns)
				SelectionSpeech.say(goals.selectedGoal.map { Self.spoken($0, format: goals.format) })
				return .handled
			}
			// The page keeps the keys behind a dialog, so the dialog's own Return must pass it by.
			.onKeyPress(.return) {
				guard takeovers?.isActive != true, let goal = goals.selectedGoal, open(goal) else { return .ignored }
				return .handled
			}
			.focusedSceneValue(\.goalActions, actions)
			.toolbar {
				ToolbarItem(placement: .primaryAction) {
					Button {
						isCreating = true
					} label: {
						Label("New Goal", systemImage: "plus")
					}
					.buttonStyle(.primary)
					.labelStyle(.titleAndIcon)
					.disabled(goals.isReadOnly)
					.accessibilityIdentifier("goals.new")
				}
				.sharedBackgroundVisibility(.hidden)
				.visibilityPriority(.high)
			}
			.takeover(isPresented: $isCreating, size: .medium) { NewGoalSheet(goals: goals) }
			.takeover(item: $closing, size: .medium) { goal in BudgetSplit(goals.closer(for: goal)) }
			.takeover(item: $retargeting, size: .small) { goal in RetargetGoalSheet(goals: goals, goal: goal) }
			.takeover(item: $choosingIcon, size: .small) { goal in GoalIconSheet(goals: goals, goal: goal) }
			.takeover(item: Binding(get: { envelopeEditor?.model }, set: { if $0 == nil { envelopeEditor = nil } }), size: .small) { model in
				TurnIntoEnvelopeSheet(model: model, name: envelopeEditor?.goal.name ?? "")
			}
			.task(id: workspace.changeCount) {
				await goals.load()
				if let id = focusing {
					focusing = nil
					goals.focus(id)
				}
			}
			// Reached from another screen with ⌘5, the sidebar still holds the
			// keys; defaultFocus only applies when the window first opens.
			.onAppear { Task { @MainActor in hasKeyFocus = true } }
			.containerIdentifier("screen.goals")
	}

	private func select(_ goal: GoalSummary) {
		goals.selection = goal.id
		hasKeyFocus = true
	}

	/// Return on a goal opens its target and date; a goal that can't be
	/// re-targeted opens the close sheet, and a closed one does nothing.
	@discardableResult
	private func open(_ goal: GoalSummary) -> Bool {
		if goal.canRetarget {
			retargeting = goal
		} else if goal.isOpen {
			closing = goal
		} else {
			return false
		}
		return true
	}

	private var actions: GoalActions {
		let goal = goals.selectedGoal
		let writable = !goals.isReadOnly
		return GoalActions(
			close: goal.flatMap { goal in writable && goal.isOpen ? { closing = goal } : nil },
			changeTarget: goal.flatMap { goal in writable && goal.canRetarget ? { retargeting = goal } : nil },
			changeIcon: goal.flatMap { goal in writable ? { choosingIcon = goal } : nil },
			reopen: goal.flatMap { goal in writable && !goal.isOpen ? { Task { await goals.reopen(goal) } } : nil }
		)
	}

	private var explainer: String? {
		goals.open.isEmpty ? nil : "A goal is money you're saving toward a target, and its ring fills as you get closer."
	}

	@ViewBuilder private var page: some View {
		if let notice = goals.oldScaleNotice {
			PageScaffold(explainer: explainer) {
				OldScaleNotice(text: notice) { await workspace.dismissOldScaleNotice() }
			} sections: { sections }
		} else {
			PageScaffold(explainer: explainer) { EmptyView() } sections: { sections }
		}
	}

	@ViewBuilder private var sections: some View {
		LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Spacing.s4, alignment: .top), count: Self.columns), spacing: Spacing.s4) {
			ForEach(goals.open) { goal in
				LargeGoalCard(goal: goal, format: goals.format, isSelected: goals.selection == goal.id, isOwnEdit: { workspace.isRightAfterOwnEdit }) { closing = goal }
					.onTapGesture { select(goal) }
					.contextMenu { menu(for: goal) }
			}
		}
		if !goals.archive.isEmpty {
			CollapsedLane(title: "Archive", count: goals.archive.count, identifier: "goals.archive", isShown: Binding(get: { goals.isArchiveShown }, set: { goals.showArchive($0) })) {
				GroupedRows {
					ForEach(goals.archive) { goal in
						ArchivedGoalRow(goal: goal, format: goals.format, isSelected: goals.selection == goal.id)
							.onTapGesture { select(goal) }
							.contextMenu { menu(for: goal) }
						if goal.id != goals.archive.last?.id {
							Divider().padding(.leading, Spacing.s4)
						}
					}
				}
			}
		}
	}

	static func move(for key: KeyEquivalent) -> GoalsScreenModel.Move? {
		switch key {
		case .leftArrow: .left
		case .rightArrow: .right
		case .upArrow: .up
		case .downArrow: .down
		default: nil
		}
	}

	@ViewBuilder private func menu(for goal: GoalSummary) -> some View {
		Group { goalMenu(for: goal) }
			.disabled(goals.isReadOnly)
	}

	@ViewBuilder private func goalMenu(for goal: GoalSummary) -> some View {
		if goal.isOpen {
			Button("Close Goal…") { closing = goal }
			if goal.canRetarget {
				Button("Change Target…") { retargeting = goal }
			}
		} else {
			Button("Reopen Goal") { Task { await goals.reopen(goal) } }
		}
		Button("Change Icon…") { choosingIcon = goal }
		if goal.isOpen {
			Button("Turn into Envelope…") { envelopeEditor = (goal, goals.turnIntoEnvelopeEditor(for: goal)) }
				.accessibilityIdentifier("goal.turnIntoEnvelope")
		}
		PinMenuButton(model: workspace, pin: .goal(id: goal.id))
		let upgrade = "goal:\(goal.categoryId)"
		if workspace.isUpgraded(upgrade) {
			Divider()
			Button("Revert Upgrade…") { Task { await workspace.revertUpgrade(upgrade) } }
				.accessibilityIdentifier("goal.revertUpgrade")
		}
	}
}

extension GoalsScreen {
	/// An open goal's card and an archived goal's row, as VoiceOver reads them.
	static func spoken(_ goal: GoalSummary, format: MoneyFormat) -> String {
		let words = GoalWords(goal, format: format)
		guard goal.isOpen else { return [goal.name, words.note, words.detail].compactMap(\.self).joined(separator: ", ") }
		return "\(goal.name), \(format.wholeCurrency(goal.progressAmount)) of \(format.wholeCurrency(goal.target)), \(words.note)"
	}
}

/// The selected goal's actions, published for the window so the Goal menu
/// reaches them from the keyboard. A `nil` action is disabled.
struct GoalActions {
	let close: (() -> Void)?
	let changeTarget: (() -> Void)?
	let changeIcon: (() -> Void)?
	let reopen: (() -> Void)?
}

extension FocusedValues {
	@Entry var goalActions: GoalActions?
}

private struct LargeGoalCard: View {
	let goal: GoalSummary
	let format: MoneyFormat
	let isSelected: Bool
	let isOwnEdit: () -> Bool
	let close: () -> Void

	private var words: GoalWords { GoalWords(goal, format: format) }

	var body: some View {
		VStack(alignment: .leading, spacing: 0) {
			GoalRing(goal: goal, tone: words.tone, size: Size.ringLarge, lineWidth: 9, showsPercent: true, isOwnEdit: isOwnEdit)
				.padding(.bottom, Spacing.s3)
			HStack(spacing: Spacing.s2) {
				if let icon = GoalIcon(goal.icon) {
					GoalIconView(icon: icon)
						.accessibilityIdentifier("goal.\(goal.id).icon.\(icon.stored)")
				}
				Text(goal.name)
					.font(.text(.heading, weight: .semibold))
			}
			GoalProgress(goal: goal, format: format)
				.padding(.top, 2)
				.padding(.bottom, Spacing.s2)
			Label {
				Moment(words.note, emoji: words.flourish)
			} icon: {
				Image(systemName: words.tone.symbol ?? "checkmark.circle")
			}
			.font(.text(.body, weight: .medium))
			.foregroundStyle(Color(words.tone.text))
			if let detail = words.detail {
				Text(detail)
					.font(.text(.body))
					.foregroundStyle(.textSecondary)
					.padding(.top, Spacing.s1)
			}
			if goal.state == .reached || goal.state == .reachedSpent {
				Button(action: close) {
					Label("Close Goal", systemImage: "archivebox")
				}
				.buttonStyle(.ghost)
				.controlSize(.small)
				.padding(.top, Spacing.s3)
				.accessibilityIdentifier("goal.\(goal.id).close")
			}
		}
		.padding(Spacing.s4)
		.frame(maxWidth: .infinity, alignment: .leading)
		.cardSurface()
		.overlay {
			RoundedRectangle(cornerRadius: Radius.section).strokeBorder(Color.focusRing, lineWidth: 2).opacity(isSelected ? 1 : 0)
		}
		.motion(.fast, value: isSelected)
		.contentShape(.rect)
		.accessibilityElement(children: .contain)
		.accessibilityLabel(GoalsScreen.spoken(goal, format: format))
		.accessibilityAddTraits(isSelected ? .isSelected : [])
		.accessibilityIdentifier("goal.\(goal.id)")
	}
}

private struct ArchivedGoalRow: View {
	let goal: GoalSummary
	let format: MoneyFormat
	let isSelected: Bool

	var body: some View {
		let words = GoalWords(goal, format: format)
		HStack {
			HStack(spacing: Spacing.s2) {
				if let icon = GoalIcon(goal.icon) {
					GoalIconView(icon: icon, size: 13)
				}
				Text(goal.name)
					.font(.text(.body, weight: .medium))
					.foregroundStyle(.textPrimary)
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			Moment(words.note, emoji: words.flourish)
				.frame(width: 200, alignment: .leading)
			Text(words.detail ?? "")
				.font(.figures(.body))
				.frame(width: 160, alignment: .trailing)
		}
		.foregroundStyle(.textSecondary)
		.padding(.horizontal, Spacing.s4)
		.frame(height: Size.row)
		.background(isSelected ? AnyShapeStyle(.accentSoft) : AnyShapeStyle(.clear))
		.selectionOutline(isSelected)
		.motion(.fast, value: isSelected)
		.contentShape(.rect)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(GoalsScreen.spoken(goal, format: format))
		.accessibilityAddTraits(isSelected ? .isSelected : [])
		.accessibilityIdentifier("goal.\(goal.id)")
	}
}
