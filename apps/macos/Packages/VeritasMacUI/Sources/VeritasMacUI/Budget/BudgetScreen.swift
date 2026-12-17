import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// The Budget screen (R-BUD-1): To Budget, then each group's envelopes with
/// their drain bars, budgeted, spent and available.
struct BudgetScreen: View {
	@Bindable var workspace: WorkspaceModel
	@State private var screen: BudgetScreenModel
	@State private var isMovingBudget = false
	/// Move budget opened from the To Budget card starts from To Budget.
	@State private var movesFromToBudget = false
	@State private var isAddingGroup = false
	@State private var showsBar = true
	@State private var celebrations = 0
	@AppStorage(ToBudgetCelebration.storageKey) private var celebratesZero = true
	@AppStorage(BudgetPreferences.showsSpentKey, store: AppPreferences.store) private var showsSpent = true
	@AppStorage(BudgetPreferences.showsBarsKey, store: AppPreferences.store) private var showsBars = true
	@FocusState private var hasKeyFocus: Bool

	init(workspace: WorkspaceModel, screen: BudgetScreenModel? = nil) {
		self.workspace = workspace
		_screen = State(initialValue: screen ?? BudgetScreenModel(workspace: workspace))
	}

	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 0) {
				if let notice = screen.sheet?.oldScaleNotice {
					OldScaleNotice(text: notice) { await workspace.dismissOldScaleNotice() }
						.padding(.bottom, Spacing.s4)
				}
				if let sheet = screen.sheet {
					if !screen.isTracking || (!workspace.isDense && !screen.goals.isEmpty) {
						VStack(spacing: Spacing.s4) {
							if !screen.isTracking {
								ToBudgetCard(sheet: sheet, dense: workspace.isDense, screen: screen, moveToCategory: {
									movesFromToBudget = true
									isMovingBudget = true
								}, celebrate: {
									if celebratesZero { celebrations += 1 }
								})
								Explainer("To Budget is money no envelope holds yet. Give it to envelopes until the card reads All assigned. If it's negative, you've given out more than you have.")
							}
							if !workspace.isDense, !screen.goals.isEmpty {
								HStack(spacing: Spacing.s4) {
									ForEach(screen.goals.prefix(2)) { goal in
										GoalCard(goal: goal, format: screen.format)
									}
								}
							}
						}
						.frame(maxWidth: .infinity)
						.padding(.bottom, workspace.isDense ? Spacing.s3 : Spacing.s6)
					}
					if workspace.isDense {
						GroupedRows {
							EnvelopeColumns(dense: true)
								.frame(height: 26)
							groups(sheet)
						}
					} else {
						Explainer("Each envelope holds money for one kind of spending. Budgeted is what you put in this month, Spent is what went out, and Available is what's left, including what carried over from last month.")
							.padding(.bottom, Spacing.s3)
						EnvelopeColumns(dense: false)
						groups(sheet)
					}
					Button {
						isAddingGroup = true
					} label: {
						Label("New group", systemImage: "plus")
					}
					.buttonStyle(.ghost)
					.disabled(screen.isReadOnly)
					.padding(.top, Spacing.s3)
					.popover(isPresented: $isAddingGroup, arrowEdge: .bottom) {
						NamePrompt(title: "New group", action: "Add group") { name in
							await screen.createGroup(named: name)
						}
					}
					.accessibilityIdentifier("budget.newGroup")
				}
			}
			.padding(.top, Spacing.s2)
			.padding(.horizontal, Spacing.s5)
			.padding(.bottom, Spacing.s6)
			.frame(maxWidth: .infinity, alignment: .leading)
			.environment(\.shownMonth, screen.sheet?.month)
			.environment(\.largeBudgetMonth, Self.isLarge(screen.groups) ? screen.sheet?.month : nil)
			.stillOnRapidRepeat(of: screen.sheet?.month)
			.onGeometryChange(for: Bool.self) { $0.size.width - 2 * Spacing.s5 >= EnvelopeLayout.widthWithBar } action: { showsBar = $0 }
			.environment(\.showsDrainBar, showsBar && showsBars)
			.environment(\.showsSpentColumn, showsSpent)
		}
		.overlay { if screen.sheet == nil { ScreenState(kind: .loading) } }
		.overlay { ConfettiBurstView(trigger: celebrations) }
		.overlay(alignment: .topLeading) {
			// Stands in for the month stepper, which sits in the toolbar out of the overlay's reach.
			Color.clear
				.frame(width: 260, height: 1)
				.tourAnchor(.month, ringed: false)
				.allowsHitTesting(false)
		}
		.overlay(alignment: .topTrailing) {
			// Stands in for Move budget, the toolbar's last button.
			Color.clear
				.frame(width: 140, height: 1)
				.tourAnchor(.more, ringed: false)
				.allowsHitTesting(false)
		}
		.background(.surfaceWindow)
		.focusable()
		.focusEffectDisabled()
		.focused($hasKeyFocus)
		.restoresKeyFocus($hasKeyFocus)
		.defaultFocus($hasKeyFocus, true)
		.focusedSceneValue(\.budgetMonths, screen.editing == nil ? BudgetMonthActions(
			canGoBack: screen.canGoBack,
			canGoForward: screen.canGoForward,
			previous: { Task { await screen.previousMonth() } },
			next: { Task { await screen.nextMonth() } }
		) : nil)
		.onKeyPress(keys: [.upArrow, .downArrow]) { press in
			guard screen.editing == nil, let action = BudgetKeys.action(for: press.key, modifiers: press.modifiers) else {
				return .ignored
			}
			switch action {
			case .moveSelection(let step): screen.moveSelection(by: step)
			case .moveToGroup(let step): screen.moveSelectionToGroup(by: step)
			}
			return .handled
		}
		.onKeyPress(.return) {
			guard screen.editing == nil, let selection = screen.selection else { return .ignored }
			screen.beginEditing(selection)
			return .handled
		}
		.onKeyPress(characters: CharacterSet(charactersIn: "0123456789.,+-*/^(")) { press in
			guard screen.editing == nil, let selection = screen.selection else { return .ignored }
			screen.beginEditing(selection)
			screen.editing?.type(press.characters)
			return .handled
		}
		.navigationTitle("Budget")
		.toolbar {
			ToolbarItem(placement: .navigation) {
				MonthStepper(screen: screen, isEditing: screen.editing != nil)
			}
			ToolbarItem(placement: .primaryAction) {
				Button {
					workspace.perform(.addTransaction)
				} label: {
					Label("Add transaction", systemImage: "plus")
				}
				.labelStyle(.titleAndIcon)
				.buttonStyle(.primary)
				.disabled(screen.isReadOnly)
				.help("Add transaction (⌘N)")
				.accessibilityIdentifier("budget.addTransaction")
			}
			ToolbarItem(placement: .primaryAction) {
				if !screen.isTracking {
					Button {
						isMovingBudget = true
					} label: {
						Label("Move budget", systemImage: "arrow.left.arrow.right")
					}
					.labelStyle(.titleAndIcon)
					.disabled(screen.sheet == nil || screen.isReadOnly)
					.accessibilityIdentifier("budget.moveBudget")
				}
			}
		}
		.sheet(isPresented: $isMovingBudget, onDismiss: { movesFromToBudget = false }) {
			MoveBudgetSheet(screen: screen, from: movesFromToBudget ? nil : screen.selection)
		}
		.task { await screen.open() }
		.onChange(of: workspace.changeCount) { Task { await screen.load() } }
		.onChange(of: screen.sheet?.allAssigned == true) { _, assigned in
			if assigned { workspace.setupFinished() }
		}
		// Closing the amount field would leave keyboard focus with the sidebar.
		// The field takes first responder through AppKit, so SwiftUI may still
		// think the screen has focus: clear it, then set it on the next turn.
		.onChange(of: screen.editingID) { _, id in
			guard id == nil else { return }
			hasKeyFocus = false
			Task { @MainActor in hasKeyFocus = true }
		}
		.containerIdentifier("screen.budget")
	}

	private func groups(_ sheet: BudgetMonth) -> some View {
		ForEach(screen.groups, id: \.id) { group in
			EnvelopeGroupView(group: group, screen: screen, dense: workspace.isDense)
		}
	}

	/// Too many rows to cross-fade each one when the month changes.
	static func isLarge(_ groups: [EnvelopeGroup]) -> Bool {
		groups.reduce(0) { $0 + $1.envelopes.count } > Motion.animatedRowLimit
	}

	/// The longest a month's title gets, so the month stepper's arrows stay put.
	static let widestMonth: String = {
		let longest = Calendar.current.monthSymbols.max { $0.count < $1.count } ?? "September"
		return "\(longest) 2026"
	}()

	static func title(_ month: Month) -> String {
		guard let date = month.date() else { return "Budget" }
		return date.formatted(.dateTime.month(.wide).year())
	}
}

struct MonthStepper: View {
	let screen: BudgetScreenModel
	let isEditing: Bool

	private var title: String { screen.sheet.map { BudgetScreen.title($0.month) } ?? "Budget" }

	private var isCurrent: Bool { screen.sheet != nil && !screen.isAwayFromThisMonth() }

	var body: some View {
		HStack(spacing: Spacing.s2) {
			ArrowStepper(
				title,
				previousTitle: "Previous month", nextTitle: "Next month",
				previousID: "budget.previousMonth", nextID: "budget.nextMonth",
				canGoBack: screen.canGoBack && !isEditing, canGoForward: screen.canGoForward && !isEditing, labelID: "budget.monthLabel", widest: BudgetScreen.widestMonth,
				marker: isCurrent ? MonthMarker.spoken(title, isCurrent: true) : nil,
				previous: { Task { await screen.previousMonth() } },
				next: { Task { await screen.nextMonth() } }
			)
			.help("Previous or next month (⌘← ⌘→)")
			Button(MonthMarker.todayTitle) { Task { await screen.goToThisMonth() } }
				.buttonStyle(.accentLink)
				.font(.text(.body, weight: .semibold))
				.disabled(isEditing || !screen.isAwayFromThisMonth())
				.opacity(screen.isAwayFromThisMonth() && !isEditing ? 1 : 0)
				.allowsHitTesting(screen.isAwayFromThisMonth() && !isEditing)
				.accessibilityHidden(!screen.isAwayFromThisMonth())
				.accessibilityLabel("Go to this month")
				.accessibilityIdentifier("budget.today")
				.help("Go to this month")
				.motion(.instant, value: screen.isAwayFromThisMonth())
		}
	}
}

struct EnvelopeColumns: View {
	let dense: Bool

	var body: some View {
		EnvelopeGrid(dense: dense) {
			Text("Envelope")
		} bar: {
			Color.clear
		} budgeted: {
			Text("Budgeted")
		} spent: {
			Text("Spent")
		} available: {
			Text("Available")
		}
		.font(.text(.caption))
		.foregroundStyle(.textTertiary)
		.lineLimit(1)
		.padding(.bottom, dense ? 0 : Spacing.s1)
	}
}

/// The column layout shared by the header, group heads and rows.
struct EnvelopeGrid<Name: View, Bar: View, Budgeted: View, Spent: View, Available: View>: View {
	let dense: Bool
	@ViewBuilder let name: Name
	@ViewBuilder let bar: Bar
	@ViewBuilder let budgeted: Budgeted
	@ViewBuilder let spent: Spent
	@ViewBuilder let available: Available

	@Environment(\.showsDrainBar) private var showsBar
	@Environment(\.showsSpentColumn) private var showsSpent

	var body: some View {
		HStack(spacing: Spacing.s4) {
			name
				.frame(minWidth: EnvelopeLayout.nameMinimum, maxWidth: .infinity, alignment: .leading)
				.layoutPriority(1)
			if !dense, showsBar {
				bar.frame(minWidth: 100, maxWidth: 160)
			}
			budgeted.frame(width: 110, alignment: .trailing)
			if showsSpent {
				spent.frame(width: 110, alignment: .trailing)
			}
			available.frame(width: 150, alignment: .trailing)
		}
		.padding(.horizontal, Spacing.s4)
	}
}

enum EnvelopeLayout {
	static let nameMinimum: CGFloat = 160
	/// The narrowest the table can be and still draw the bar beside a readable name.
	static let widthWithBar: CGFloat = nameMinimum + 100 + 110 + 110 + 150 + 4 * Spacing.s4 + 2 * Spacing.s4
}

extension EnvironmentValues {
	/// False when the Budget table is too narrow for the drain bar and a readable name.
	@Entry var showsDrainBar = true
	/// Settings › Budget screen › Show the Spent column.
	@Entry var showsSpentColumn = true
}

/// The core's one-time notice about amounts saved at an older scale (CLS-12.20).
struct OldScaleNotice: View {
	let text: String
	let dismiss: () async -> Void

	var body: some View {
		HStack(alignment: .firstTextBaseline, spacing: Spacing.s4) {
			Text(text)
				.font(.text(.caption))
				.foregroundStyle(.textSecondary)
				.fixedSize(horizontal: false, vertical: true)
				.accessibilityIdentifier("oldScaleNotice")
			Spacer(minLength: 0)
			Button("Dismiss") { Task { await dismiss() } }
				.accessibilityIdentifier("oldScaleNotice.dismiss")
		}
	}
}
