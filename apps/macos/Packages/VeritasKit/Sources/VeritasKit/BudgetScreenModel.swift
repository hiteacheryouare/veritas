import Foundation
import Observation
import VeritasCore

/// The Budget screen: one month of envelopes, the edit in progress, and the
/// budget actions (R-BUD-1, R-BUD-3, R-BUD-4).
@MainActor
@Observable
public final class BudgetScreenModel {
	public private(set) var month: Month
	public private(set) var sheet: BudgetMonth? {
		didSet { shownMemo = nil }
	}
	/// The To Budget card's popover for the month (TB-10.1).
	public private(set) var toBudgetActions: ToBudgetActions?
	/// The popover's read failed; it offers Try Again rather than an alert.
	public private(set) var toBudgetActionsFailed = false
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

	public enum QuickAction: Hashable, Sendable {
		case assign
		case fundGoals
	}
	public private(set) var goals: [GoalSummary] = []
	public var selection: String?
	public private(set) var editing: AmountFieldModel?
	public private(set) var editingID: String?

	@ObservationIgnored let workspace: WorkspaceModel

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

	public func hasUpgradedKind(_ categoryID: String) -> Bool {
		workspace.isUpgraded("kind:\(categoryID)")
	}

	public func revertUpgradedKind(_ categoryID: String) async {
		await workspace.revertUpgrade("kind:\(categoryID)")
	}

	public init(workspace: WorkspaceModel, month: Month? = nil) {
		self.workspace = workspace
		self.month = month ?? BudgetPreferences.openingMonth(current: Self.currentMonth())
	}

	public static func currentMonth(_ now: Date = AppClock.shared.now, calendar: Calendar = .current) -> Month {
		CivilDate.month(now, calendar: calendar)
	}

	public func isAwayFromThisMonth(now: Date = AppClock.shared.now, calendar: Calendar = .current) -> Bool {
		!MonthMarker.isCurrent(month, now: now, calendar: calendar)
	}

	public func goToThisMonth() async {
		quickStep = nil
		cancelConfirmation()
		month = Self.currentMonth()
		await load()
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
		let showsHidden: Bool
		let groups: [EnvelopeGroup]
		let envelopes: [String: EnvelopeRow]
		let groupIndex: [String: Int]
	}

	@ObservationIgnored private var shownMemo: Shown?

	private var shown: Shown {
		let showsHidden = workspace.showsHiddenEnvelopes
		guard let sheet else { return Shown(showsHidden: showsHidden, groups: [], envelopes: [:], groupIndex: [:]) }
		if let shownMemo, shownMemo.showsHidden == showsHidden { return shownMemo }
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
		let made = Shown(showsHidden: showsHidden, groups: groups, envelopes: envelopes, groupIndex: groupIndex)
		shownMemo = made
		return made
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

	public var canGoBack: Bool {
		guard let sheet else { return false }
		return sheet.month != sheet.firstMonth
	}

	public var canGoForward: Bool {
		guard let sheet else { return false }
		return sheet.month != sheet.lastMonth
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

	public func load() async {
		loadGeneration += 1
		let generation = loadGeneration
		guard let loaded = await workspace.budgetMonth(month) else { return }
		let openGoals = await workspace.goals().filter(\.isOpen)
		let actions = await workspace.toBudgetActions(loaded.month)
		guard generation == loadGeneration else { return }
		if sheet != loaded { sheet = loaded }
		Signposts.pageReady()
		toBudgetActions = actions
		toBudgetActionsFailed = actions == nil
		month = loaded.month
		BudgetPreferences.rememberViewed(loaded.month)
		goals = openGoals
		if workspace.foldsGroupsOnNextLoad {
			workspace.foldsGroupsOnNextLoad = false
			workspace.setCollapsedGroups(Set(loaded.groups.map(\.id)))
		}
		if let selection, !envelopeIDs.contains(selection) {
			self.selection = nil
		}
		refreshEditing()
	}

	/// An undo or redo can change the cell under an open field. An untouched
	/// field shows the new value, and the field closes if its envelope is gone.
	private func refreshEditing() {
		guard let id = editingID, let editing else { return }
		guard let envelope = envelope(id) else { return cancelEditing() }
		if editing.isUntouched, envelope.budgeted != editing.original {
			self.editing = AmountFieldModel(amount: envelope.budgeted, style: workspace.numberStyle, reader: reader)
		}
	}

	public func previousMonth() async {
		guard canGoBack else { return }
		quickStep = nil
		cancelConfirmation()
		month = Self.shift(month, by: -1)
		await load()
	}

	public func nextMonth() async {
		guard canGoForward else { return }
		quickStep = nil
		cancelConfirmation()
		month = Self.shift(month, by: 1)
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


	public func beginEditing(_ id: String) {
		guard !isReadOnly, let envelope = envelope(id), group(of: id)?.isIncome == false else { return }
		selection = id
		editingID = id
		editing = AmountFieldModel(amount: envelope.budgeted, style: workspace.numberStyle, reader: reader)
	}

	public func cancelEditing() {
		editing = nil
		editingID = nil
	}

	/// Saves the edit; on success moves to the next (or previous) envelope's
	/// field, as Return and Shift-Return do in Actual's budget.
	public func commitEditing(thenMove step: Int = 0) async {
		guard let editing, let id = editingID else { return }
		guard let amount = await editing.commit() else { return }
		if amount != envelope(id)?.budgeted {
			guard await workspace.perform(.setBudget(month: month, categoryId: id, amount: amount)) else { return }
			await load()
		}
		cancelEditing()
		guard step != 0, let next = neighbour(of: id, step: step, skippingIncome: true) else { return }
		beginEditing(next)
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
		let actions = await workspace.toBudgetActions(month)
		toBudgetActions = actions
		toBudgetActionsFailed = actions == nil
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

	public func confirmQuickAction() async {
		guard let action = confirming else { return }
		confirming = nil
		await run(action)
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

	public func confirmHold() async -> Bool {
		guard let amount = holdConfirming?.amount else { return false }
		holdConfirming = nil
		return await holdForNextMonth(amount)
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

	public func setCarryover(_ id: String, _ carryover: Bool) async {
		if await workspace.perform(.setCarryover(month: month, categoryId: id, carryover: carryover)) { await load() }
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
	public func taxBucket(of id: String) async -> String? {
		await workspace.categoryHistory(id)?.taxBucket
	}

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

	nonisolated static func shift(_ month: Month, by step: Int) -> Month {
		let index = Int(month.year) * 12 + Int(month.month) - 1 + step
		return Month(year: Int32(index / 12), month: UInt32(index % 12 + 1))
	}
}
