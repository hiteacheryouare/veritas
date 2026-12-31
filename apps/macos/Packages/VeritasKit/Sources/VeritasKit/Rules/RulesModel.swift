import Foundation
import Observation
import VeritasCore

/// A rule open in the sentence editor.
public struct RuleEditing: Hashable, Sendable {
	/// Nil for a new rule.
	public let id: String?
	public var draft: RuleDraft {
		didSet {
			conditionRows.match(count: draft.conditions.count)
			actionRows.match(count: draft.actions.count)
		}
	}
	/// Which row is which while rows come and go, so what's typed in one stays with it.
	public private(set) var conditionRows: RowIdentities
	public private(set) var actionRows: RowIdentities
	/// The core's `Invalid` message, shown beside the sentence.
	public var problem: String?

	public init(id: String?, draft: RuleDraft, problem: String? = nil) {
		self.id = id
		self.draft = draft
		self.problem = problem
		conditionRows = RowIdentities(count: draft.conditions.count)
		actionRows = RowIdentities(count: draft.actions.count)
	}

	public static func == (one: RuleEditing, other: RuleEditing) -> Bool {
		one.id == other.id && one.draft == other.draft && one.problem == other.problem
	}

	public func hash(into hasher: inout Hasher) {
		hasher.combine(id)
		hasher.combine(draft)
		hasher.combine(problem)
	}

	/// Line `line`'s actions, its allocation first.
	public func actionRows(line: UInt32) -> [RowIdentities.Row] {
		actionIndices(line: line).map { actionRows.rows[$0] }
	}

	/// Each split line, by its first action.
	public var splitRows: [SplitRow] {
		splitLines.compactMap { line in actionRows(line: line).first.map { SplitRow(id: $0.id, line: line) } }
	}

	public struct SplitRow: Identifiable, Hashable, Sendable {
		public let id: UUID
		public let line: UInt32
	}

	public mutating func removeCondition(at index: Int) {
		guard draft.conditions.indices.contains(index) else { return }
		conditionRows.remove(at: index)
		draft.conditions.remove(at: index)
	}

	mutating func insertAction(_ action: RuleAction, at index: Int) {
		actionRows.insert(at: index)
		draft.actions.insert(action, at: index)
	}

	mutating func removeActions(where isRemoved: (RuleAction) -> Bool) {
		for index in draft.actions.indices.reversed() where isRemoved(draft.actions[index]) { actionRows.remove(at: index) }
		draft.actions.removeAll(where: isRemoved)
	}

	public mutating func removeAction(at index: Int) {
		guard draft.actions.indices.contains(index), draft.actions[index].op != .setSplitAmount else { return }
		actionRows.remove(at: index)
		draft.actions.remove(at: index)
	}

	public var isNew: Bool { id == nil }
	public var isSplit: Bool { draft.actions.contains { $0.splitIndex > 0 } }
}

/// One row "Apply to existing" would change.
public struct RulePreviewRow: Hashable, Identifiable, Sendable {
	public let match: RuleMatch

	public init(match: RuleMatch) {
		self.match = match
	}

	public var id: String { match.transactionId }
	public var reconciled: Bool { match.reconciled }

	/// A reconciled row whose amount or account would change: applying moves
	/// a reconciled balance (Fred on #63 and #73).
	public var movesReconciledBalance: Bool {
		match.changes.contains(where: movesReconciledBalance)
	}

	public func movesReconciledBalance(_ change: RuleFieldChange) -> Bool {
		reconciled && (change.field == .amount || change.field == .account)
	}
}

/// "Apply to existing": the preview, the rows ticked, and the result.
public struct RuleApplying: Hashable, Identifiable, Sendable {
	/// The same for as long as it's open, whatever it lists.
	public var id = UUID()
	public let source: RuleSource
	public let rows: [RulePreviewRow]
	public var selected: Set<String>
	public var problem: String?

	public var reconciledRows: [RulePreviewRow] { rows.filter(\.reconciled) }
}

/// The Rules page: every rule as a sentence, the sentence editor and
/// "Apply to existing" (R-RULE-2, R-RULE-3).
@MainActor
@Observable
public final class RulesModel {
	public private(set) var rules: [RuleSentence] = []
	/// Each bill's date from the core, by schedule id, so a bill's rule says its schedule in words.
	public private(set) var schedules: [String: BillDate] = [:]
	/// Where each bill is filed, so its rule names what it opens.
	public private(set) var filings: [String: BillFiling] = [:]
	/// What each schedule is called, for a change that links to it.
	public private(set) var scheduleNames: [String: String] = [:]
	/// False until the first load has finished, so the screen can show it's loading.
	public private(set) var hasLoaded = false
	/// Why the figures on this page couldn't be read, until a read works.
	public private(set) var failure: LoadFailure?
	public private(set) var names = BudgetNames.empty
	public var query = ""
	public var editing: RuleEditing?
	public var applying: RuleApplying?
	/// The budget's `changeCount` when `applying` was read.
	@ObservationIgnored private var previewedAt = 0
	@ObservationIgnored private var isApplying = false
	/// Set while a preview is being found.
	public private(set) var isPreviewing = false

	@ObservationIgnored let workspace: WorkspaceModel

	public init(workspace: WorkspaceModel) {
		self.workspace = workspace
	}

	public var format: MoneyFormat { workspace.format }
	public var numberStyle: NumberStyle { workspace.numberStyle }
	public var reader: any AmountReader { CoreAmountReader() }
	public var isReadOnly: Bool { workspace.readOnly != nil }

	/// A search is offered once there are more rules than a glance takes in.
	public var isSearchable: Bool { rules.count > 10 }

	/// The rules whose sentence has every word typed.
	public var shown: [RuleSentence] {
		let typed = query.split(separator: " ")
		guard isSearchable, !typed.isEmpty else { return rules }
		return rules.filter { rule in
			var schedule: BillDate?
			var filing: BillFiling?
			if case .bill(let id) = rule.access { (schedule, filing) = (schedules[id], filings[id]) }
			let words = RuleWords.sentence(rule, names: names, format: format, schedule: schedule, filing: filing)
			let text = (words.conditions + words.actions).joined(separator: " ")
			return typed.allSatisfy { text.localizedStandardContains($0) }
		}
	}

	public func load() async {
		defer { hasLoaded = true }
		async let names = workspace.budgetNames()
		let today = WorkspaceModel.today()
		let loaded = await workspace.attempt { try await $0.rules() }
		let bills = await workspace.report { try await $0.bills(today: today) }
		self.names = await names
		switch loaded {
		case .success(let loaded):
			rules = loaded
			failure = nil
		case .failure(let error): failure = LoadFailure(error, loading: .rules, after: failure)
		case nil: break
		}
		if let bills {
			schedules = Dictionary(bills.compactMap { bill in bill.draft.map { (bill.id, $0.date) } }, uniquingKeysWith: { first, _ in first })
			scheduleNames = Dictionary(bills.map { ($0.id, $0.shownName) }, uniquingKeysWith: { first, _ in first })
			filings = Dictionary(bills.map { ($0.id, $0.filing) }, uniquingKeysWith: { first, _ in first })
		}
	}

	/// Actual's new rule: when imported payee contains something, set the category.
	public func startNew() {
		let draft = RuleDraft(
			stage: .default, conditionsOp: .and,
			conditions: [RuleCondition(field: .importedPayee, op: .contains, value: .text(text: ""))],
			actions: [RuleAction(op: .set, field: .category, value: .id(id: nil), splitIndex: 0)]
		)
		editing = RuleEditing(id: nil, draft: draft)
	}

	public func edit(_ rule: RuleSentence) {
		guard case .editable = rule.access else { return }
		editing = RuleEditing(id: rule.id, draft: RuleDraft(stage: rule.stage, conditionsOp: rule.conditionsOp, conditions: rule.conditions, actions: rule.actions))
	}

	public func cancelEditing() {
		editing = nil
	}

	@discardableResult
	public func save() async -> Bool {
		guard let editing else { return false }
		let command: Command = if let id = editing.id {
			.editRule(ruleId: id, draft: editing.draft)
		} else {
			.createRule(draft: editing.draft)
		}
		self.editing?.problem = nil
		let saved = await workspace.perform(command) { self.editing?.problem = $0 }
		if saved {
			self.editing = nil
			await load()
		}
		return saved
	}

	@discardableResult
	public func delete(_ ruleId: String) async -> Bool {
		let deleted = await workspace.perform(.deleteRule(ruleId: ruleId))
		if deleted {
			if editing?.id == ruleId { editing = nil }
			await load()
		}
		return deleted
	}

	/// Finds the rows the rule would change. The editor's draft previews
	/// unsaved; a saved rule previews as stored. Every row starts ticked, as in
	/// Actual, except reconciled ones, which stay pickable (Ryan's ruling).
	public func preview(_ source: RuleSource) async {
		isPreviewing = true
		defer { isPreviewing = false }
		let change = workspace.changeCount
		guard let result = await workspace.attempt({ session in
			try await session.rulePreview(source).map(RulePreviewRow.init)
		}) else { return }
		switch result {
		case .success(let rows):
			previewedAt = change
			applying = RuleApplying(source: source, rows: rows, selected: Set(rows.filter { !$0.reconciled }.map(\.id)))
		case .failure(let error):
			if case .draft = source {
				editing?.problem = ErrorPresentation.coreMessage(error)
			} else {
				workspace.present(error)
			}
		}
	}

	public func toggle(_ rowId: String) {
		guard var applying else { return }
		if applying.selected.contains(rowId) { applying.selected.remove(rowId) } else { applying.selected.insert(rowId) }
		self.applying = applying
	}

	@discardableResult
	public func apply() async -> Bool {
		guard let applying, !applying.selected.isEmpty, !isApplying else { return false }
		isApplying = true
		defer { isApplying = false }
		self.applying?.problem = nil
		let command = await workspace.checked({ self.applying?.id == applying.id ? applyCommand : nil }, by: rereadIfChanged)
		guard let command, self.applying?.problem == nil else { return false }
		let applied = await workspace.perform(command) { self.applying?.problem = $0 }
		if applied, self.applying?.id == applying.id { self.applying = nil }
		return applied
	}

	private var applyCommand: Command? {
		applying.map { applying in .applyRule(source: applying.source, transactionIds: applying.rows.map(\.id).filter(applying.selected.contains)) }
	}

	/// The rule changes the rows as they are when it's applied, so a list that isn't the one on screen is shown instead.
	private func rereadIfChanged() async {
		let change = workspace.changeCount
		guard change != previewedAt, let shown = applying else { return }
		let read = await workspace.attempt { try await $0.rulePreview(shown.source).map(RulePreviewRow.init) }
		// Closed meanwhile, or open on something else.
		guard applying?.id == shown.id else { return }
		switch read {
		case .success(let rows)?:
			previewedAt = change
			guard rows != shown.rows else { return }
			let known = Dictionary(uniqueKeysWithValues: shown.rows.map { ($0.id, $0) })
			let ticked = rows.filter { row in
				guard let before = known[row.id], before.reconciled == row.reconciled else { return !row.reconciled }
				return applying?.selected.contains(row.id) == true
			}
			applying = RuleApplying(id: shown.id, source: shown.source, rows: rows, selected: Set(ticked.map(\.id)), problem: RuleWords.changedWhileOpen(isEmpty: rows.isEmpty))
		case .failure(let error)?: applying?.problem = ErrorPresentation.coreMessage(error)
		case nil: break
		}
	}

	/// A bill's rule is edited through its bill.
	public func openBill(_ scheduleId: String) async {
		await workspace.openBill(scheduleId)
	}
}
