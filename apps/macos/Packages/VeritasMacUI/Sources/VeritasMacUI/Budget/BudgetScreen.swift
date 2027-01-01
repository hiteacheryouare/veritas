import AppKit
import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// The Budget screen (R-BUD-1): To Budget, then each group's envelopes with
/// their drain bars, budgeted, spent and available. A wide window shows
/// several months side by side (design/layouts.md, multi-month budget).
struct BudgetScreen: View {
	@Bindable var workspace: WorkspaceModel
	@State private var screen: BudgetScreenModel
	@State private var scroll: BudgetScroll
	@State private var isMovingBudget = false
	@State private var closing: BudgetSplitModel?
	/// Move budget opened from the To Budget card starts from To Budget.
	@State private var movesFromToBudget = false
	@State private var isAddingGroup = false
	@State private var newFromMenu: NewFromMenuSheet.Kind?
	@State private var showsBar = true
	@State private var celebrations = 0
	@AppStorage(ToBudgetCelebration.storageKey) private var celebratesZero = true
	@AppStorage(BudgetPreferences.showsSpentKey, store: AppPreferences.store) private var showsSpent = true
	@AppStorage(BudgetPreferences.showsBarsKey, store: AppPreferences.store) private var showsBars = true
	@FocusState private var hasKeyFocus: Bool

	init(workspace: WorkspaceModel, screen: BudgetScreenModel? = nil, scroll: BudgetScroll? = nil) {
		_scroll = State(initialValue: scroll ?? BudgetScroll())
		self.workspace = workspace
		_screen = State(initialValue: screen ?? BudgetScreenModel(workspace: workspace))
	}

	private var isMultiMonth: Bool { screen.sheets.count > 1 }

	/// The page inside its scroll view, at the width the person's window gives it.
	@ViewBuilder var months: some View {
		if isMultiMonth {
			monthsPage
		} else {
			singlePage
		}
	}

	var body: some View {
		ScrollViewReader { proxy in
			ScrollView { months.coordinateSpace(.named(BudgetScroll.page)) }
				.tracksStuckHeader(scroll)
			.onChange(of: screen.newEnvelopeRequest) { _, group in
				guard let group else { return }
				// The rows below the fold aren't built until the page reaches them, and a group's id isn't known before then.
				proxy.scrollTo(BudgetScroll.rows, anchor: .top)
				Task { proxy.scrollTo(group, anchor: .center) }
			}
			.onChange(of: screen.revealedEnvelope) { _, envelope in
				guard let envelope, let group = screen.group(of: envelope) else { return }
				proxy.scrollTo(BudgetScroll.rows, anchor: .top)
				Task {
					proxy.scrollTo(group.id, anchor: .top)
					Task { proxy.scrollTo(envelope, anchor: .center) }
				}
			}
		}
		.scrollEdgeEffectStyle(.hard, for: .top)
		// The count is read from the width the window gives, which the months can't widen, or a page wider than its pane loops.
		.frame(minWidth: 0, maxWidth: .infinity)
		.onGeometryChange(for: Int.self) { MonthsLayout.fitting(pageWidth: $0.size.width) } action: { count in
			if screen.setFittingMonthCount(count) { Task { await screen.load() } }
		}
		.loads(screen.sheet == nil, failure: screen.failure, in: workspace) { await screen.load() }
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
		.onBecomingKey(takeKeysIfNothingHasThem)
		.focusedSceneValue(\.budgetMonths, screen.editing == nil ? BudgetMonthActions(
			canGoBack: screen.canGoBack,
			canGoForward: screen.canGoForward,
			previous: { Task { await screen.previousMonth() } },
			next: { Task { await screen.nextMonth() } }
		) : nil)
		.focusedSceneValue(\.budgetMenu, menuActions)
		.pageKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow]) { press in
			guard screen.editing == nil, !isTypingInAField, let action = BudgetKeys.action(for: press.key, modifiers: press.modifiers) else {
				return .ignored
			}
			switch action {
			case .moveSelection(let step):
				screen.moveSelection(by: step)
				SelectionSpeech.say(Self.spokenSelection(screen))
			case .moveToGroup(let step):
				screen.moveSelectionToGroup(by: step)
				SelectionSpeech.say(Self.spokenSelection(screen))
			case .moveMonth(let step):
				guard isMultiMonth else { return .handled }
				Task { await screen.moveFocus(by: step) }
			}
			return .handled
		}
		.pageKeyPress(.return) {
			guard screen.editing == nil, !isTypingInAField, let selection = screen.selection else { return .ignored }
			screen.beginEditing(selection)
			return .handled
		}
		.pageKeyPress(characters: CharacterSet(charactersIn: "0123456789.,+-*/^(")) { press in
			guard screen.editing == nil, !isTypingInAField, let selection = screen.selection else { return .ignored }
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
					Label("Add Transaction", systemImage: "plus")
				}
				.labelStyle(.titleAndIcon)
				.buttonStyle(.primary)
				.disabled(screen.isReadOnly)
				.help("Add transaction (⌘N)")
				.accessibilityIdentifier("budget.addTransaction")
			}
			.sharedBackgroundVisibility(.hidden)
			.visibilityPriority(.high)
			ToolbarItem(placement: .primaryAction) {
				if !screen.isTracking {
					Button {
						isMovingBudget = true
					} label: {
						Label("Move Budget", systemImage: "arrow.left.arrow.right")
					}
					.labelStyle(.titleAndIcon)
					.disabled(screen.sheet == nil || screen.isReadOnly)
					.accessibilityIdentifier("budget.moveBudget")
				}
			}
		}
		.takeover(isPresented: $isMovingBudget, size: .medium, onDismiss: { movesFromToBudget = false }) {
			MoveBudgetSheet(screen: screen, from: movesFromToBudget ? nil : screen.selection)
		}
		.takeover(item: $closing, size: .medium) { BudgetSplit($0) }
		.takeover(item: $newFromMenu, size: .small) { NewFromMenuSheet(kind: $0, screen: screen) }
		.task { await screen.open() }
		.task(id: screen.month) { await screen.readFocusedActions() }
		.onChange(of: workspace.changeCount) { Task { await screen.load() } }
		.onChange(of: workspace.chosenMonthCount) {
			if screen.applyMonthCount() { Task { await screen.load() } }
		}
		.onChange(of: screen.sheet?.allAssigned == true) { _, assigned in
			if assigned { workspace.setupFinished() }
		}
		.onChange(of: isMultiMonth ? celebrationReading : nil) { old, new in
			if let old, let new, celebratesZero, ToBudgetCelebration.plays(from: old, to: new) { celebrations += 1 }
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

	/// The single-month card plays its own burst. With several months, the focused month's To Budget does.
	private var celebrationReading: ToBudgetCelebration.Reading? {
		screen.sheet.map { ToBudgetCelebration.Reading(month: $0.month, allAssigned: $0.allAssigned) }
	}

	private var monthsPage: some View {
		LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
			if let notice = screen.sheet?.oldScaleNotice {
				OldScaleNotice(text: notice) { await workspace.dismissOldScaleNotice() }
					.padding(.bottom, Spacing.s4)
			}
			if let result = screen.quickResult {
				ToBudgetResultLine(text: result, screen: screen)
					.padding(.bottom, Spacing.s3)
					.motionTransition(.reveal)
			}
			BudgetHeaderTop(scroll: scroll)
			Section {
				VStack(spacing: 0) {
					ForEach(screen.groups, id: \.id) { group in
						EnvelopeGroupView(group: group, screen: screen, workspace: workspace, dense: workspace.isDense, months: screen.months)
							.id(group.id)
					}
				}
				.cardSurface()
				.id(BudgetScroll.rows)
				newGroupButton
				archivedBalances
			} header: {
				MonthsHeader(screen: screen, scroll: scroll, moveToCategory: {
					movesFromToBudget = true
					isMovingBudget = true
				})
			}
		}
		.motion(.settle, value: screen.quickResult)
		.padding(.top, Spacing.s2)
		.padding(.horizontal, Spacing.s5)
		.padding(.bottom, Spacing.s6)
		.frame(maxWidth: .infinity, alignment: .leading)
		.environment(\.largeBudgetMonth, Self.isLarge(screen.groups) ? screen.sheets.first?.month : nil)
		.stillOnRapidRepeat(of: screen.sheets.first?.month)
		.environment(\.showsDrainBar, showsBars)
		.environment(\.showsSpentColumn, showsSpent)
	}

	/// A prompt's popover sits inside this page's view tree, so its key presses reach these handlers too.
	private var isTypingInAField: Bool {
		NSApp.keyWindow?.firstResponder is NSText
	}

	/// defaultFocus doesn't land at launch: the window itself keeps first responder, and the
	/// focus state already reads true, so it's cleared first, as `restoresKeyFocus` does.
	private func takeKeysIfNothingHasThem(in window: NSWindow) {
		guard window.isKeyWindow, window.firstResponder === window else { return }
		hasKeyFocus = false
		Task { @MainActor in hasKeyFocus = true }
	}

	private var menuActions: BudgetMenuActions {
		let writable = !screen.isReadOnly && screen.sheet != nil
		let folded = screen.groups.filter { screen.isCollapsed($0.id) }.count
		let screen = screen
		var actions = BudgetMenuActions()
		if writable {
			if !screen.isTracking { actions.moveBudget = { isMovingBudget = true } }
			if !screen.groupsForNewEnvelopes.isEmpty { actions.addEnvelope = addEnvelope }
			actions.addGroup = { newFromMenu = .group }
			if let id = screen.selection, screen.canClose(id), let envelope = screen.spendingEnvelopes.first(where: { $0.id == id }) {
				actions.closeEnvelope = { closing = screen.closer(for: id, name: envelope.name) }
			}
		}
		if folded < screen.groups.count { actions.collapseAll = { Task { await screen.setAllGroupsCollapsed(true) } } }
		if folded > 0 { actions.expandAll = { Task { await screen.setAllGroupsCollapsed(false) } } }
		return actions
	}

	/// Into the selected envelope's group, through that group's own prompt; with
	/// nothing selected, or income selected, the takeover asks which group.
	private func addEnvelope() {
		if let selection = screen.selection, let owner = screen.group(of: selection), !owner.isIncome {
			screen.newEnvelopeRequest = owner.id
		} else {
			newFromMenu = .envelope
		}
	}

	@ViewBuilder private var archivedBalances: some View {
		if !screen.archivedBalances.isEmpty {
			ArchivedBalances(screen: screen) { closing = screen.closer(for: $0.categoryId, name: $0.name) }
		}
	}

	private var newGroupButton: some View {
		Button {
			isAddingGroup = true
		} label: {
			Label("New Group", systemImage: "plus")
		}
		.buttonStyle(.ghost)
		.disabled(screen.isReadOnly)
		.padding(.top, Spacing.s3)
		.veritasPopover(isPresented: $isAddingGroup, arrowEdge: .bottom) {
			NamePrompt(title: "New group", action: "Add Group", close: { isAddingGroup = false }) { name in
				await screen.createGroup(named: name)
			}
		}
		.accessibilityIdentifier("budget.newGroup")
	}

	private var singlePage: some View {
		LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
			if let notice = screen.sheet?.oldScaleNotice {
				OldScaleNotice(text: notice) { await workspace.dismissOldScaleNotice() }
					.padding(.bottom, Spacing.s4)
			}
			if let sheet = screen.sheet {
				if !screen.isTracking || (!workspace.isDense && !screen.goals.isEmpty) {
					VStack(spacing: Spacing.s4) {
						if !screen.isTracking {
							VStack(alignment: .leading, spacing: Spacing.s2) {
								ToBudgetCard(sheet: sheet, dense: workspace.isDense, screen: screen, moveToCategory: {
									movesFromToBudget = true
									isMovingBudget = true
								}, celebrate: {
									if celebratesZero { celebrations += 1 }
								})
								Explainer("To Budget is money no envelope holds yet. Give it to your envelopes until the card reads All assigned, and if it goes negative, you've given out more than you have.")
							}
							.frame(maxWidth: ToBudgetCard.maxWidth)
						}
						if !workspace.isDense, !screen.goals.isEmpty {
							GoalCardRow(goals: Array(screen.goals.prefix(2)), format: screen.format, isOwnEdit: { workspace.isRightAfterOwnEdit })
						}
					}
					.frame(maxWidth: .infinity)
					.padding(.bottom, workspace.isDense ? Spacing.s3 : Spacing.s6)
				}
				if !workspace.isDense {
					Explainer("Each envelope holds money for one kind of spending. Budgeted is what you put in this month, Spent is what went out, and Available is what's left, including what carried over from last month.")
						.padding(.bottom, Spacing.s3)
				}
				singleMonthCount
				BudgetHeaderTop(scroll: scroll)
				Section {
					if workspace.isDense {
						GroupedRows { groups(sheet) }
							.id(BudgetScroll.rows)
					} else {
						VStack(alignment: .leading, spacing: 0) { groups(sheet) }
							.id(BudgetScroll.rows)
					}
					newGroupButton
					archivedBalances
				} header: {
					StickyColumns(scroll: scroll, sheet: sheet, screen: screen) {
						movesFromToBudget = true
						isMovingBudget = true
					}
				}
			}
		}
		.padding(.top, Spacing.s2)
		.padding(.horizontal, Spacing.s5)
		.padding(.bottom, Spacing.s6)
		.frame(maxWidth: .infinity, alignment: .leading)
		.environment(\.shownMonth, screen.sheet?.month)
		.environment(\.largeBudgetMonth, Self.isLarge(screen.groups) ? screen.sheet?.month : nil)
		.stillOnRapidRepeat(of: screen.sheet?.month)
		.onGeometryChange(for: Bool.self) { EnvelopeLayout.showsBar(pageWidth: $0.size.width) } action: { showsBar = $0 }
		.environment(\.showsDrainBar, showsBar && showsBars)
		.environment(\.showsSpentColumn, showsSpent)
	}

	/// One month chosen in a window wide enough for more: the way back to several.
	@ViewBuilder private var singleMonthCount: some View {
		if screen.fittingMonthCount > 1 {
			MonthCountMenu(screen: screen, isEditing: screen.editing != nil)
				.padding(.leading, Spacing.s4)
				.padding(.bottom, Spacing.s2)
		}
	}

	private func groups(_ sheet: BudgetMonth) -> some View {
		ForEach(screen.groups, id: \.id) { group in
			EnvelopeGroupView(group: group, screen: screen, workspace: workspace, dense: workspace.isDense)
				.id(group.id)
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

	/// The longest a range of months gets, across a new year.
	static let widestRange: String = {
		let longest = Calendar.current.shortMonthSymbols.max { $0.count < $1.count } ?? "Sep"
		return "\(longest) 2026 to \(longest) 2027"
	}()

	static func title(_ month: Month) -> String {
		guard let date = month.date() else { return "Budget" }
		return date.formatted(.dateTime.month(.wide).year())
	}
}

struct MonthStepper: View {
	let screen: BudgetScreenModel
	let isEditing: Bool

	private var title: String {
		if let first = screen.sheets.first, let last = screen.sheets.last, first.month != last.month {
			return BudgetMonthsWords.range(first.month, last.month)
		}
		return screen.sheet.map { BudgetScreen.title($0.month) } ?? "Budget"
	}

	/// With several months, the current one is marked in its column head instead.
	private var isCurrent: Bool { screen.sheets.count == 1 && !screen.isAwayFromThisMonth() }

	var body: some View {
		HStack(spacing: Spacing.s2) {
			ArrowStepper(
				title,
				previousTitle: "Previous Month", nextTitle: "Next Month",
				previousID: "budget.previousMonth", nextID: "budget.nextMonth",
				canGoBack: screen.canGoBack && !isEditing, canGoForward: screen.canGoForward && !isEditing, labelID: "budget.monthLabel", widest: screen.sheets.count > 1 ? BudgetScreen.widestRange : BudgetScreen.widestMonth,
				marker: isCurrent ? MonthMarker.spoken(title, isCurrent: true) : nil,
				previous: { Task { await screen.previousMonth() } },
				next: { Task { await screen.nextMonth() } }
			)
			.overlay {
				SeasonalReader(model: screen.workspace) { seasonal in
					let showsStartingJanuary = screen.sheets.count == 1 && screen.sheet.map { seasonal.sparkles(year: $0.month.year, month: $0.month.month) } == true
					NewYearSparkle(marker: showsStartingJanuary ? seasonal.marker(for: .newYear) : nil, isPreview: seasonal.isPretend)
				}
			}
			if screen.isAwayFromThisMonth() {
				today
					.motionTransition(.reveal)
			}
		}
		.motion(.instant, value: screen.isAwayFromThisMonth())
	}

	private var today: some View {
		Button(MonthMarker.todayTitle) { Task { await screen.goToThisMonth() } }
			.buttonStyle(.accentLink)
			.font(.text(.body, weight: .semibold))
			.disabled(isEditing)
			.padding(.trailing, Spacing.s3)
			.accessibilityLabel("Go to This Month")
			.accessibilityIdentifier("budget.today")
			.help("Go to this month")
	}
}

/// The column layout shared by the header, group heads and rows.
struct EnvelopeGrid<Name: View, Bar: View, Budgeted: View, Spent: View, Available: View>: View {
	let dense: Bool
	/// A group's head has no bar, so its name takes the bar's room too.
	var nameSpansBar = false
	@ViewBuilder let name: Name
	@ViewBuilder let bar: Bar
	@ViewBuilder let budgeted: Budgeted
	@ViewBuilder let spent: Spent
	@ViewBuilder let available: Available

	@Environment(\.showsDrainBar) private var showsBar
	@Environment(\.showsSpentColumn) private var showsSpent

	var body: some View {
		HStack(spacing: EnvelopeLayout.columnGap) {
			name
				.frame(minWidth: EnvelopeLayout.nameMinimum, maxWidth: .infinity, alignment: .leading)
				.layoutPriority(1)
			if !dense, showsBar, !nameSpansBar {
				bar.frame(minWidth: 0, maxWidth: 100).layoutPriority(2)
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
	static let nameMinimum: CGFloat = 136
	/// Between two figures, in one month or in each month of several.
	static let columnGap = Spacing.s4
	/// The narrowest the table can be and still draw the bar beside a readable name.
	static let widthWithBar: CGFloat = nameMinimum + 100 + 110 + 110 + 150 + 4 * Spacing.s4 + 2 * Spacing.s4

	/// The one-month page draws the bar once its table, inside the page's gutters, has that much room.
	static func showsBar(pageWidth: CGFloat) -> Bool {
		pageWidth - 2 * Spacing.s5 >= widthWithBar
	}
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
		Notice(.info, text) { Task { await dismiss() } }
			.accessibilityIdentifier("oldScaleNotice")
	}
}

extension BudgetScreen {
	/// The selected envelope as its row reads.
	static func spokenSelection(_ screen: BudgetScreenModel) -> String? {
		guard let id = screen.selection, let envelope = screen.envelope(id) else { return nil }
		return EnvelopeRowView.spoken(envelope, isIncome: screen.group(of: id)?.isIncome == true, format: screen.format)
	}
}
