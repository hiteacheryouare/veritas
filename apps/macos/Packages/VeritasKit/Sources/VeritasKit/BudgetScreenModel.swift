import Foundation
import Observation
import VeritasCore

/// The Budget screen: one month of envelopes or several side by side, the
/// edit in progress, and the budget actions (R-BUD-1, R-BUD-3, R-BUD-4).
@MainActor
@Observable
public final class BudgetScreenModel {
	/// The focused month: where the keyboard, the toolbar and the To Budget
	/// actions work. With one month on screen, it's that month.
	public private(set) var month: Month
	/// The months on screen, oldest first.
	public private(set) var sheets: [BudgetMonth] = [] {
		didSet {
			shownMemo = nil
			cellsMemo = nil
		}
	}

	/// The focused month's sheet.
	public var sheet: BudgetMonth? {
		sheets.first { $0.month == month } ?? sheets.first
	}

	public var months: [Month] { sheets.map(\.month) }

	/// The months that fit the window right now, which the month count menus offer.
	public var fittingMonthCount: Int { workspace.fittingMonthCount }
	/// The months on screen once the next read lands.
	public private(set) var monthCount = 1
	/// The window's first month as asked of the core, which may move it back.
	@ObservationIgnored private var windowStart: Month
	/// With several months on screen, where ⌘←, ⌘→ and Today move the focus
	/// once their months land, so the focus never names a month that isn't
	/// on screen yet.
	@ObservationIgnored private var pendingMonth: Month?

	/// The To Budget popover's read is for one month: the focused one (TB-10.1).
	private var actions: (month: Month, read: ToBudgetActions?)?
	/// Why the figures on this page couldn't be read, until a read works.
	public private(set) var failure: LoadFailure?

	public var toBudgetActions: ToBudgetActions? {
		actions?.month == month ? actions?.read : nil
	}

	/// The popover's read failed; it offers Try Again rather than an alert.
	public var toBudgetActionsFailed: Bool {
		guard let actions, actions.month == month else { return false }
		return actions.read == nil
	}
	/// What the last quick action did, shown under To Budget with Undo
	/// (TB-2.4), only while that action is still the latest step, so its Undo
	/// can't undo a later edit instead. Cleared when the month changes.
	public var quickResult: String? {
		guard let quickStep, quickStep.step == workspace.stepCount else { return nil }
		return quickStep.text
	}

	private var quickStep: (text: String, step: Int)?
	/// The action whose plan the popover is showing before it writes (TB-2.7).
	public private(set) var confirming: QuickAction?
	/// The amount Hold is asking to confirm and what the core says it writes (TB-2.7).
	public private(set) var holdConfirming: (amount: Int64, preview: HoldPreview)?
	@ObservationIgnored private var isConfirming = false
	private var runningPlan: ToBudgetPlanView?

	public enum QuickAction: Hashable, Sendable {
		case assign
		case fundGoals
	}
	public private(set) var goals: [GoalSummary] = []
	/// Archived envelopes that hold money or are overspent this month (TB-13.15).
	public private(set) var archivedBalances: [ArchivedBalance] = []
	public var selection: String?
	public private(set) var editing: AmountFieldModel?
	public private(set) var editingID: String?
	/// The month the open field writes to.
	public private(set) var editingMonth: Month?

	@ObservationIgnored public let workspace: WorkspaceModel

	/// MIG-1.5: the upgrade gave this category its debt or savings kind, so
	/// its menu offers Revert.
	/// The picker for a category's emoji (R-ACC).
	public func emojiEditor(for categoryID: String) -> CategoryEmojiModel {
		CategoryEmojiModel(workspace: workspace, categoryID: categoryID)
	}

	public func turnIntoGoalEditor(for categoryID: String) -> TurnIntoGoalModel {
		TurnIntoGoalModel(workspace: workspace, categoryID: categoryID)
	}

	/// An open goal already holds this envelope's place, so there is nothing to turn.
	public func isGoal(_ categoryID: String) -> Bool {
		goals.contains { $0.categoryId == categoryID }
	}

	/// Each envelope's TAX-2 bucket, from the core's tax setup.
	public private(set) var taxBuckets: [String: TaxBucket] = [:]

	/// Envelopes whose stored bucket Veritas doesn't know: the menu says "Unknown bucket" and checks nothing (TAX-10).
	public private(set) var unknownTaxBuckets: Set<String> = []

	/// The checked bucket again, or None with no bucket, is no change.
	public func setTaxBucket(_ categoryID: String, _ bucket: TaxBucket?) async {
		guard unknownTaxBuckets.contains(categoryID) || taxBuckets[categoryID] != bucket else { return }
		if await workspace.perform(.setCategoryTaxBucket(categoryId: categoryID, bucket: bucket)) { await load() }
	}

	public func hasUpgradedKind(_ categoryID: String) -> Bool {
		workspace.isUpgraded("kind:\(categoryID)")
	}

	public func revertUpgradedKind(_ categoryID: String) async {
		await workspace.revertUpgrade("kind:\(categoryID)")
	}

	public init(workspace: WorkspaceModel, month: Month? = nil) {
		self.workspace = workspace
		let month = month ?? BudgetPreferences.openingMonth(current: Self.currentMonth())
		self.month = month
		self.windowStart = month
	}

	public static func currentMonth(_ now: Date = AppClock.shared.now, calendar: Calendar = .current) -> Month {
		CivilDate.month(now, calendar: calendar)
	}

	/// With several months on screen, Today shows only when none of them is this month.
	public func isAwayFromThisMonth(now: Date = AppClock.shared.now, calendar: Calendar = .current) -> Bool {
		let shown = sheets.count > 1 ? months : [month]
		return !shown.contains { MonthMarker.isCurrent($0, now: now, calendar: calendar) }
	}

	public func goToThisMonth() async {
		quickStep = nil
		cancelConfirmation()
		let current = Self.currentMonth()
		if sheets.count > 1 { pendingMonth = current } else { month = current }
		windowStart = current.adding(months: -BudgetMonthCount.focusIndex(count: monthCount))
		await load()
	}

	/// The window's width changed: as many months as fit, up to the chosen count.
	public func fit(_ count: Int) async {
		if setFittingMonthCount(count) { await load() }
	}

	/// `fit` for a layout pass, which can't wait: `true` when the months on screen need reading again.
	@discardableResult
	public func setFittingMonthCount(_ count: Int) -> Bool {
		workspace.fittingMonthCount = min(max(count, 1), BudgetMonthCount.most)
		return applyMonthCount()
	}

	/// The month count menu's choice, `nil` for Auto.
	public var chosenMonthCount: Int? { workspace.chosenMonthCount }

	/// The month count menu: remembered for every budget.
	public func chooseMonthCount(_ count: Int?) async {
		workspace.chooseMonthCount(count)
		if applyMonthCount() { await load() }
	}

	/// Shows the count the window fits and the person chose, `true` when the
	/// months on screen need reading again. A read under way asked for the
	/// old count, so it's read again; only the latest read lands. Before the
	/// first read there's nothing to read again.
	/// A new count keeps the focused month in view, placed where Today puts
	/// this month.
	@discardableResult
	public func applyMonthCount() -> Bool {
		let count = BudgetMonthCount.shown(fitting: fittingMonthCount, chosen: workspace.chosenMonthCount)
		guard count != monthCount else { return false }
		monthCount = count
		windowStart = (pendingMonth ?? month).adding(months: -BudgetMonthCount.focusIndex(count: count))
		return loadGeneration > 0
	}

	/// Moves the focus to another month on screen, as a click in its column does.
	public func focus(_ target: Month) {
		pendingMonth = nil
		guard target != month, months.contains(target) else { return }
		quickStep = nil
		cancelConfirmation()
		month = target
		BudgetPreferences.rememberViewed(target)
	}

	/// ← and →: the neighbouring month on screen. Past either end the window
	/// steps a month, as ⌘← and ⌘→ do.
	public func moveFocus(by step: Int) async {
		guard let index = months.firstIndex(of: month) else { return }
		let target = index + step
		if months.indices.contains(target) {
			focus(months[target])
			await readFocusedActions()
		} else if step < 0 {
			await previousMonth()
		} else {
			await nextMonth()
		}
	}

	/// Reads the To Budget actions for the focused month unless they're already here.
	public func readFocusedActions() async {
		let focused = month
		guard actions?.month != focused, sheet?.month == focused else { return }
		let read = await workspace.toBudgetActions(focused)
		guard month == focused else { return }
		actions = (focused, read)
	}

	public var format: MoneyFormat { workspace.format }

	public var isReadOnly: Bool { workspace.readOnly != nil }

	/// A tracking budget has no To Budget, holds, covers or carryover (R-BUD-2).
	public var isTracking: Bool { workspace.readOnly == .trackingBudget }

	public var numberStyle: NumberStyle { workspace.numberStyle }

	/// Read when each field opens, so a field always uses the open budget's places.
	public var reader: any AmountReader { workspace.budgetAmountReader }

	/// The groups and envelopes on screen: hidden ones only while Show Hidden is on.
	public var groups: [EnvelopeGroup] { shown.groups }

	/// Every row asks for its envelope and group as it draws, so they're
	/// worked out once per sheet rather than once per row.
	private struct Shown {
		let month: Month
		let showsHidden: Bool
		let groups: [EnvelopeGroup]
		let envelopes: [String: EnvelopeRow]
		let groupIndex: [String: Int]
	}

	@ObservationIgnored private var shownMemo: Shown?

	private var shown: Shown {
		let showsHidden = workspace.showsHiddenEnvelopes
		guard let sheet else { return Shown(month: month, showsHidden: showsHidden, groups: [], envelopes: [:], groupIndex: [:]) }
		if let shownMemo, shownMemo.showsHidden == showsHidden, shownMemo.month == sheet.month { return shownMemo }
		let groups = showsHidden ? sheet.groups : sheet.groups.compactMap { group in
			guard !group.hidden else { return nil }
			var visible = group
			visible.envelopes = group.envelopes.filter { !$0.hidden }
			return visible
		}
		var envelopes: [String: EnvelopeRow] = [:]
		var groupIndex: [String: Int] = [:]
		for (index, group) in groups.enumerated() {
			for envelope in group.envelopes {
				envelopes[envelope.id] = envelope
				groupIndex[envelope.id] = index
			}
		}
		let made = Shown(month: sheet.month, showsHidden: showsHidden, groups: groups, envelopes: envelopes, groupIndex: groupIndex)
		shownMemo = made
		return made
	}

	/// Each month's envelopes and group figures by id, for the columns of a multi-month window.
	private struct Cells {
		let envelopes: [Month: [String: EnvelopeRow]]
		let groups: [Month: [String: EnvelopeGroup]]
	}

	@ObservationIgnored private var cellsMemo: Cells?

	private var cells: Cells {
		if let cellsMemo { return cellsMemo }
		var envelopes: [Month: [String: EnvelopeRow]] = [:]
		var groups: [Month: [String: EnvelopeGroup]] = [:]
		for sheet in sheets {
			groups[sheet.month] = Dictionary(sheet.groups.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
			envelopes[sheet.month] = Dictionary(sheet.groups.flatMap(\.envelopes).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
		}
		let made = Cells(envelopes: envelopes, groups: groups)
		cellsMemo = made
		return made
	}

	public func envelope(_ id: String, in month: Month) -> EnvelopeRow? {
		cells.envelopes[month]?[id]
	}

	public func group(_ id: String, in month: Month) -> EnvelopeGroup? {
		cells.groups[month]?[id]
	}

	public var hasHiddenEnvelopes: Bool {
		sheet?.groups.contains { $0.hidden || $0.envelopes.contains(where: \.hidden) } ?? false
	}

	/// Groups whose envelopes are showing. A folded group still shows its totals.
	private var shownGroups: [EnvelopeGroup] {
		groups.filter { !isCollapsed($0.id) }
	}

	/// Envelopes on screen in order, income last, for ↑ and ↓. A folded group has none.
	public var envelopeIDs: [String] {
		shownGroups.flatMap { $0.envelopes.map(\.id) }
	}

	public func isCollapsed(_ groupID: String) -> Bool {
		workspace.collapsedGroups.contains(groupID)
	}

	/// Folds or opens one group. With `all`, every group follows the one that
	/// was clicked: all fold when it was open, all open when it was folded.
	/// An open Budgeted edit in a group that folds is saved first, or dropped
	/// when its amount can't be read.
	public func toggleGroup(_ groupID: String, all: Bool = false) async {
		let fold = !isCollapsed(groupID)
		let folding: Set<String> = fold ? (all ? Set(groups.map(\.id)) : [groupID]) : []
		if let id = editingID, let owner = group(of: id)?.id, folding.contains(owner) {
			await commitEditing()
			cancelEditing()
		}
		var folded = workspace.collapsedGroups
		if all {
			folded = folding
		} else if fold {
			folded.insert(groupID)
		} else {
			folded.remove(groupID)
		}
		workspace.setCollapsedGroups(folded)
		if let selection, !envelopeIDs.contains(selection) {
			self.selection = nil
		}
	}

	/// Budget › Collapse All Groups and Expand All Groups, whatever is selected.
	public func setAllGroupsCollapsed(_ folded: Bool) async {
		if folded, editingID != nil {
			await commitEditing()
			cancelEditing()
		}
		workspace.setCollapsedGroups(folded ? Set(groups.map(\.id)) : [])
		if let selection, !envelopeIDs.contains(selection) {
			self.selection = nil
		}
	}

	/// The groups a new envelope can go in: every one but income's.
	public var groupsForNewEnvelopes: [EnvelopeGroup] {
		groups.filter { !$0.isIncome }
	}

	/// Where Budget › Add Envelope… puts the envelope: the selected envelope's
	/// group, else the first shown spending group.
	public var groupForNewEnvelope: String? {
		if let selection, let owner = group(of: selection), !owner.isIncome { return owner.id }
		return groupsForNewEnvelopes.first { !$0.hidden }?.id ?? groupsForNewEnvelopes.first?.id
	}

	/// A group whose New Envelope prompt Budget › Add Envelope… asked to open.
	public var newEnvelopeRequest: String?
	/// An envelope another page opened Budget on, for the page to scroll to.
	public private(set) var revealedEnvelope: String?

	private func revealPendingEnvelope() {
		guard let id = workspace.takePendingEnvelope(), let group = group(of: id) else { return }
		if isCollapsed(group.id) { workspace.setCollapsedGroups(workspace.collapsedGroups.subtracting([group.id])) }
		selection = id
		revealedEnvelope = id
	}

	public var canGoBack: Bool {
		guard let first = sheets.first else { return false }
		return first.month != first.firstMonth
	}

	public var canGoForward: Bool {
		guard let last = sheets.last else { return false }
		return last.month != last.lastMonth
	}

	/// An edit reloads the sheet more than once, and ⌘→ can start the next
	/// month's load meanwhile. Only the latest load lands, so a slow one never
	/// takes the screen back a month or shows a sheet from before the edit.
	@ObservationIgnored private var loadGeneration = 0

	/// The screen appeared: Actual's months as of now, then the sheet.
	public func open() async {
		await workspace.refreshBudgetRange()
		await load()
	}

	/// One read for every month on screen. The focus stays on its month when
	/// that month is still on screen, and moves to the nearest end otherwise.
	public func load() async {
		loadGeneration += 1
		let generation = loadGeneration
		let (from, count, today) = (windowStart, monthCount, WorkspaceModel.today())
		let answer = await workspace.attempt { try await $0.budgetMonths(from: from, count: count, today: today) }
		if case .failure(let error)? = answer, generation == loadGeneration {
			failure = LoadFailure(error, loading: .budget, after: failure)
		}
		guard case .success(let loaded)? = answer, let first = loaded.first, let last = loaded.last else { return }
		let onScreen = { (month: Month) in min(max(month, first.month), last.month) }
		let focused = onScreen(pendingMonth ?? month)
		let openGoals = await workspace.goals().filter(\.isOpen)
		let read = await workspace.toBudgetActions(focused)
		let setup = await workspace.taxSetup()
		let archived = await workspace.attempt { try await $0.archivedBalances(today: today) }
		guard generation == loadGeneration else { return }
		if case .success(let held)? = archived, archivedBalances != held { archivedBalances = held }
		if sheets != loaded { sheets = loaded }
		if failure != nil { failure = nil }
		Signposts.pageReady()
		windowStart = first.month
		// A click in another column during the reads keeps its focus.
		month = onScreen(pendingMonth ?? month)
		pendingMonth = nil
		if month == focused { actions = (focused, read) }
		BudgetPreferences.rememberViewed(month)
		goals = openGoals
		if let setup {
			let loadedBuckets = Dictionary(setup.categories.compactMap { line in line.bucket.map { (line.categoryId, $0) } }, uniquingKeysWith: { first, _ in first })
			if taxBuckets != loadedBuckets { taxBuckets = loadedBuckets }
			let unknown = Set(setup.categories.filter(\.unknownBucket).map(\.categoryId))
			if unknownTaxBuckets != unknown { unknownTaxBuckets = unknown }
		}
		if workspace.foldsGroupsOnNextLoad {
			workspace.foldsGroupsOnNextLoad = false
			workspace.setCollapsedGroups(Set(first.groups.map(\.id)))
		}
		if let selection, !envelopeIDs.contains(selection) {
			self.selection = nil
		}
		revealPendingEnvelope()
		refreshEditing()
	}

	/// An undo or redo can change the cell under an open field. An untouched
	/// field shows the new value, and the field closes if its envelope is gone.
	private func refreshEditing() {
		guard let id = editingID, let editing, let editingMonth else { return }
		guard let envelope = envelope(id, in: editingMonth) else { return cancelEditing() }
		if editing.isUntouched, envelope.budgeted != editing.original {
			self.editing = AmountFieldModel(amount: envelope.budgeted, style: workspace.numberStyle, reader: reader)
		}
	}

	/// ⌘← and ⌘→ move every month on screen, and the focus with them.
	public func previousMonth() async {
		guard canGoBack else { return }
		await step(by: -1)
	}

	public func nextMonth() async {
		guard canGoForward else { return }
		await step(by: 1)
	}

	private func step(by months: Int) async {
		quickStep = nil
		cancelConfirmation()
		if sheets.count > 1 {
			pendingMonth = (pendingMonth ?? month).adding(months: months)
		} else {
			month = month.adding(months: months)
		}
		windowStart = windowStart.adding(months: months)
		await load()
	}

	public func envelope(_ id: String) -> EnvelopeRow? {
		shown.envelopes[id]
	}

	/// The envelope's overspent state in the month its own sheet is for, which is
	/// what the screen shows. `month` moves before the new sheet arrives, so it
	/// can't stand in for the sheet's month.
	public func barReading(_ id: String) -> BarSnap.Reading? {
		guard let sheet, let envelope = envelope(id) else { return nil }
		return BarSnap.Reading(month: sheet.month, overspent: envelope.tone == .overspent)
	}

	public func group(of id: String) -> EnvelopeGroup? {
		let shown = shown
		return shown.groupIndex[id].map { shown.groups[$0] }
	}


	/// Opens the Budgeted field for the envelope in `month`, the focused month
	/// when it's `nil`. Editing another month on screen moves the focus there.
	public func beginEditing(_ id: String, in month: Month? = nil) {
		let target = month ?? self.month
		guard !isReadOnly, let envelope = envelope(id, in: target), group(of: id)?.isIncome == false else { return }
		focus(target)
		selection = id
		editingID = id
		editingMonth = target
		editing = AmountFieldModel(amount: envelope.budgeted, style: workspace.numberStyle, reader: reader)
	}

	public func cancelEditing() {
		editing = nil
		editingID = nil
		editingMonth = nil
	}

	/// Saves the edit; on success moves to the next (or previous) envelope's
	/// field in the same month, as Return and Shift-Return do in Actual's budget.
	public func commitEditing(thenMove step: Int = 0) async {
		guard let editing, let id = editingID, let target = editingMonth else { return }
		guard let amount = await editing.commit() else { return }
		if amount != envelope(id, in: target)?.budgeted {
			guard await workspace.perform(.setBudget(month: target, categoryId: id, amount: amount)) else { return }
			await load()
		}
		cancelEditing()
		guard step != 0, let next = neighbour(of: id, step: step, skippingIncome: true) else { return }
		beginEditing(next, in: target)
	}


	public func moveSelection(by step: Int) {
		let ids = envelopeIDs
		guard !ids.isEmpty else { return }
		guard let current = selection, ids.contains(current) else {
			selection = step > 0 ? ids.first : ids.last
			return
		}
		selection = neighbour(of: current, step: step, skippingIncome: false) ?? current
	}

	/// ⌥↑ and ⌥↓: the first envelope of the previous or next group.
	public func moveSelectionToGroup(by step: Int) {
		let groups = shownGroups.filter { !$0.envelopes.isEmpty }
		guard !groups.isEmpty else { return }
		let index = selection.flatMap { id in groups.firstIndex { $0.envelopes.contains { $0.id == id } } }
		let target = index.map { min(max($0 + step, 0), groups.count - 1) } ?? (step > 0 ? 0 : groups.count - 1)
		selection = groups[target].envelopes.first?.id
	}

	private func neighbour(of id: String, step: Int, skippingIncome: Bool) -> String? {
		let ids = shownGroups
			.filter { !skippingIncome || !$0.isIncome }
			.flatMap { $0.envelopes.map(\.id) }
		guard let index = ids.firstIndex(of: id) else { return nil }
		let next = index + step
		return ids.indices.contains(next) ? ids[next] : nil
	}


	public func moveBudget(amount: Int64, from: String?, to: String?) async -> Bool {
		let moved = await workspace.perform(.moveBudget(month: month, amount: amount, fromCategoryId: from, toCategoryId: to))
		if moved { await load() }
		return moved
	}

	public func coverOverspending(_ id: String, from: String?) async -> Bool {
		let covered = await workspace.perform(.coverOverspending(month: month, categoryId: id, fromCategoryId: from, amount: nil))
		if covered { await load() }
		return covered
	}

	public func holdForNextMonth(_ amount: Int64) async -> Bool {
		let held = await workspace.perform(.holdForNextMonth(month: month, amount: amount))
		if held { await load() }
		return held
	}

	/// Reads the popover's actions again after a failure.
	public func reloadToBudgetActions() async {
		let focused = month
		let read = await workspace.toBudgetActions(focused)
		guard month == focused else { return }
		actions = (focused, read)
	}

	/// TB-3: one command, one undo step. The result line says what it wrote.
	public func assignToUnderfunded() async {
		await quickAction(.assignToUnderfunded(month: month), counting: .envelopes)
	}

	/// TB-4: the current month only; the read disables it otherwise.
	public func fundGoalsMonthly() async {
		await quickAction(.fundGoalsMonthly(month: month), counting: .goals)
	}

	/// The popover's click on a quick action: with `requiresConfirm` it only
	/// shows the plan, otherwise it runs at once (TB-2.7).
	public func startQuickAction(_ action: QuickAction) async {
		guard let actions = toBudgetActions else { return }
		let plan = action == .assign ? actions.assign : actions.fundGoals
		if plan.requiresConfirm {
			confirming = action
		} else {
			await run(action)
		}
	}

	/// `false` keeps the plan open: it's another one by now, which has to be read first.
	@discardableResult
	public func confirmQuickAction() async -> Bool {
		guard let action = confirming, !isConfirming else { return false }
		isConfirming = true
		defer { isConfirming = false }
		let shown = plan(of: action)
		await reloadToBudgetActions()
		guard confirming == action, plan(of: action) == shown else { return false }
		// The popover still shows the plan while it's written, and the plan there is after that is an empty one.
		runningPlan = shown
		await run(action)
		runningPlan = nil
		if confirming == action { confirming = nil }
		return true
	}

	/// The plan `confirming` asks about.
	public var planToConfirm: ToBudgetPlanView? { runningPlan ?? confirming.flatMap(plan) }

	private func plan(of action: QuickAction) -> ToBudgetPlanView? {
		action == .assign ? toBudgetActions?.assign : toBudgetActions?.fundGoals
	}

	/// Hold's click: `true` when it wrote. With `requiresConfirm` it only
	/// keeps the amount for the confirm step.
	public func startHold(_ amount: Int64) async -> Bool {
		if toBudgetActions?.hold.requiresConfirm == true,
		   let preview = await workspace.holdPreview(month, amount: amount) {
			holdConfirming = (amount, preview)
			return false
		}
		return await holdForNextMonth(amount)
	}

	/// `false` keeps the plan open when it's another one by now, which has to be read first.
	public func confirmHold() async -> Bool {
		guard let (amount, shown) = holdConfirming, !isConfirming else { return false }
		isConfirming = true
		defer { isConfirming = false }
		let now = await workspace.holdPreview(month, amount: amount)
		guard holdConfirming?.amount == amount else { return false }
		if let now, now != shown {
			holdConfirming = (amount, now)
			return false
		}
		guard await holdForNextMonth(amount) else { return false }
		holdConfirming = nil
		return true
	}

	public func cancelConfirmation() {
		confirming = nil
		holdConfirming = nil
	}

	private func run(_ action: QuickAction) async {
		switch action {
		case .assign: await assignToUnderfunded()
		case .fundGoals: await fundGoalsMonthly()
		}
	}

	/// Undoes the last quick action, the step its result line offers.
	public func undoQuickAction() async {
		guard quickResult != nil else { return }
		quickStep = nil
		await workspace.undo()
		await load()
	}

	public func dismissQuickResult() {
		quickStep = nil
	}

	private func quickAction(_ command: Command, counting: ToBudgetWords.Counting) async {
		guard let before = sheet else { return }
		guard await workspace.perform(command) else { return }
		let step = workspace.stepCount
		await load()
		guard let after = sheet else { return }
		// Both figures come from the sheet before and after the command, so the
		// count and the amount describe the same writes.
		let budgeted = { (month: BudgetMonth) in
			Dictionary(month.groups.flatMap(\.envelopes).map { ($0.id, $0.budgeted) }, uniquingKeysWith: { first, _ in first })
		}
		let was = budgeted(before)
		let written = budgeted(after).filter { id, amount in amount != (was[id] ?? 0) }.count
		quickStep = (ToBudgetWords.result(assigned: before.toBudget - after.toBudget, count: written, counting: counting, format: format), step)
	}

	public func resetHold() async {
		if await workspace.perform(.resetHold(month: month)) { await load() }
	}

	/// Rolls overspending over from `month`, the focused month when it's `nil`.
	public func setCarryover(_ id: String, _ carryover: Bool, in month: Month? = nil) async {
		if await workspace.perform(.setCarryover(month: month ?? self.month, categoryId: id, carryover: carryover)) { await load() }
	}

	public func setNote(_ id: String, _ text: String) async {
		if await workspace.perform(.setCategoryNote(categoryId: id, text: text)) { await load() }
	}

	public func setGroupNote(_ id: String, _ text: String) async {
		await run(.setCategoryGroupNote(groupId: id, text: text))
	}

	/// What happens when the user deletes an envelope (R-BUD-5): one with
	/// history is archived instead, and a real delete moves its history.
	public enum Removal: Hashable, Sendable {
		case delete
		case archive(transactions: UInt64, budgetedMonths: UInt64, taxBucket: String?)
	}

	public func removal(for id: String) async -> Removal? {
		guard let history = await workspace.categoryHistory(id) else { return nil }
		if history.transactions == 0, history.budgetedMonths == 0 { return .delete }
		return .archive(transactions: history.transactions, budgetedMonths: history.budgetedMonths, taxBucket: history.taxBucket)
	}

	/// The tax bucket a category's history would count under, for TAX-8.
	@discardableResult
	public func run(_ command: Command) async -> Bool {
		let done = await workspace.perform(command)
		if done { await load() }
		return done
	}

	public func createEnvelope(in groupID: String, named name: String) async -> Bool {
		if isCollapsed(groupID) { await toggleGroup(groupID) }
		return await run(.createCategory(groupId: groupID, name: name))
	}

	public func renameEnvelope(_ id: String, to name: String) async -> Bool {
		await run(.renameCategory(categoryId: id, name: name))
	}

	public func setHidden(_ id: String, _ hidden: Bool) async {
		await run(.setCategoryHidden(categoryId: id, hidden: hidden))
	}

	@discardableResult
	public func archive(_ id: String) async -> Bool {
		await run(.archiveCategory(categoryId: id))
	}

	/// Income and a tracking budget have no balance to share, so there an
	/// envelope is only archived (TB-13.16).
	public func canClose(_ id: String) -> Bool {
		!isTracking && spendingEnvelopes.contains { $0.id == id }
	}

	/// The close dialog for an envelope, or for the open goal it holds.
	public func closer(for id: String, name: String) -> BudgetSplitModel {
		let goal = goals.first { $0.categoryId == id && $0.isOpen }
		return BudgetSplitModel(workspace: workspace, job: goal.map { .closeGoal(id: $0.id) } ?? .close, categoryID: id, name: name, goal: goal)
	}

	public func coverSplitter(for envelope: EnvelopeRow, from source: String?) -> BudgetSplitModel {
		BudgetSplitModel(workspace: workspace, job: .cover(month), categoryID: envelope.id, name: envelope.name, source: source)
	}

	public enum Archiving {
		case done
		case needsClosing(BudgetSplitModel)
		case failed
	}

	/// Archives an envelope that holds nothing now or later, and asks for the
	/// close dialog when it does (TB-13.13).
	public func archiveOrClose(_ id: String, name: String) async -> Archiving {
		let closer = closer(for: id, name: name)
		if canClose(id) {
			if closer.goal != nil { return .needsClosing(closer) }
			await closer.refresh()
			guard closer.closing?.holdsNothing == true else { return .needsClosing(closer) }
		}
		return await archive(id) ? .done : .failed
	}

	@discardableResult
	public func delete(_ id: String) async -> Bool {
		await run(.deleteCategory(categoryId: id))
	}

	public func delete(_ id: String, movingHistoryTo destination: String) async -> Bool {
		await run(.deleteCategoryMovingHistory(categoryId: id, toCategoryId: destination))
	}

	/// Drops `id` before `beforeID` in `groupID`, or at the end when `beforeID` is `nil`.
	public func moveEnvelope(_ id: String, to groupID: String, before beforeID: String?) async {
		guard id != beforeID else { return }
		await run(.moveCategory(categoryId: id, groupId: groupID, beforeCategoryId: beforeID))
	}

	/// The envelope's place among its group's visible envelopes, for Move Up
	/// and Move Down: the keyboard and menu way to reorder (R-BUD-5).
	private func position(of id: String) -> (group: EnvelopeGroup, index: Int)? {
		for group in groups {
			if let index = group.envelopes.firstIndex(where: { $0.id == id }) { return (group, index) }
		}
		return nil
	}

	public func canMoveEnvelope(_ id: String, by step: Int) -> Bool {
		guard let (group, index) = position(of: id) else { return false }
		return group.envelopes.indices.contains(index + step)
	}

	public func moveEnvelope(_ id: String, by step: Int) async {
		guard let (group, index) = position(of: id), group.envelopes.indices.contains(index + step) else { return }
		let after = index + step + (step > 0 ? 1 : 0)
		let before = group.envelopes.indices.contains(after) ? group.envelopes[after].id : nil
		await moveEnvelope(id, to: group.id, before: before)
	}

	public func createGroup(named name: String) async -> Bool {
		await run(.createCategoryGroup(name: name))
	}

	public func renameGroup(_ id: String, to name: String) async -> Bool {
		await run(.renameCategoryGroup(groupId: id, name: name))
	}

	public func setGroupHidden(_ id: String, _ hidden: Bool) async {
		await run(.setCategoryGroupHidden(groupId: id, hidden: hidden))
	}

	public func moveGroup(_ id: String, before beforeID: String?) async {
		guard id != beforeID else { return }
		await run(.moveCategoryGroup(groupId: id, beforeGroupId: beforeID))
	}

	/// Envelopes that can give budget: those with money available, in screen order.
	public var sources: [EnvelopeRow] {
		groups.filter { !$0.isIncome }.flatMap(\.envelopes).filter { $0.available > 0 }
	}

	public var spendingEnvelopes: [EnvelopeRow] {
		groups.filter { !$0.isIncome }.flatMap(\.envelopes)
	}

}
