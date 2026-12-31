import Foundation
import Observation
import VeritasCore

/// What an import can set up (docs/finance/migration.md MIG-1): one list, already chosen, and one button.
/// Onboarding ends on it, and Budget › Upgrade to Veritas Features… opens it for any budget.
@MainActor
@Observable
public final class UpgradeModel: Identifiable {
	/// In the order the list shows them (MIG-1.3).
	public enum Group: String, CaseIterable, Identifiable, Sendable {
		case goals, debt, bills, reports

		public var id: Self { self }

		init(_ conversion: MigrationConversion) {
			self = switch conversion {
			case .goal: .goals
			case .kind: .debt
			case .bill: .bills
			case .report: .reports
			}
		}
	}

	/// What a Revert needs from the user before it writes (MIG-4.7, MIG-5.6).
	public enum Question: Identifiable {
		case kind(key: String, change: MigrationKindChange, effects: [MigrationEffect], replaces: CategoryKind?)
		case group(key: String, message: String)

		public var id: String {
			switch self {
			case .kind(let key, _, _, _), .group(let key, _): key
			}
		}
	}

	/// The checked goal the button stopped at, and what its field said then.
	public struct MissingTarget: Hashable, Sendable {
		public let key: String
		let text: String
		/// Pressing again stops there again.
		let press: Int
	}

	/// The two rows that aren't one suggestion each.
	public nonisolated static let billsRow = "bills"
	public nonisolated static let accountsRow = "accounts"

	public private(set) var suggestions: [MigrationSuggestion]?
	public private(set) var failure: LoadFailure?
	public private(set) var applied: [AppliedMigration] = []
	/// MIG-11.1: every open account with its detected and chosen type.
	public private(set) var accountRows: [MigrationAccount] = []
	/// MIG-11.3: only the labels the user changed, by account id.
	public private(set) var pendingLabels: [String: String] = [:]
	public private(set) var ticked: Set<String> = []
	/// The boxes the person set. They stay as they left them while the rows are read again (MIG-11.1).
	public private(set) var decided: [String: Bool] = [:]
	/// The rows that are open.
	public var opened: Set<String> = []
	/// The groups showing the ones we aren't sure of.
	public var showsUnsure: Set<Group> = []
	public var showsDismissed = false { didSet { settleBoxes() } }
	public var writesNoteInActual: Set<String> = []
	/// (c) The kind the user picked, when it differs from the proposal.
	public private(set) var kinds: [String: CategoryKind] = [:]
	/// (d) The name and icon the user typed or picked. An empty name or icon
	/// sets none.
	public var displayNames: [String: String] = [:]
	public var icons: [String: String] = [:]
	/// What each listed bill's tile shows now, by schedule id.
	private var tiles: [String: IconChoice] = [:]
	public private(set) var targets: [String: AmountFieldModel] = [:]
	/// What each target field comes to, when that's more than nothing.
	public private(set) var amounts: [String: Int64] = [:]
	/// The date each goal is wanted by, for those that have one.
	public private(set) var dates: [String: Date] = [:]
	public private(set) var missing: MissingTarget?
	public private(set) var isApplying = false
	public private(set) var problem: String?
	/// The core's old-scale notice, shown before any goal is ticked (MIG-4.6).
	public private(set) var oldScaleNotice: String?
	public var question: Question?
	/// What the last Revert left alone and why.
	public private(set) var revertNotes: [String] = []

	@ObservationIgnored private let workspace: WorkspaceModel
	@ObservationIgnored private let today: String
	/// The rows whose figures follow something the person changed (MIG-2.4).
	@ObservationIgnored private var edited: Set<String> = []
	@ObservationIgnored private var typing: [String: Task<Void, Never>] = [:]
	@ObservationIgnored private var loads = 0
	/// The last load that finished, which trails `loads` while one runs.
	@ObservationIgnored private var loaded = 0
	@ObservationIgnored private var presses = 0

	public init(workspace: WorkspaceModel, today: String = WorkspaceModel.today()) {
		self.workspace = workspace
		self.today = today
	}

	public nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }

	public var format: MoneyFormat { workspace.format }

	// MARK: The list

	public var visible: [MigrationSuggestion] {
		(suggestions ?? []).filter { showsDismissed || !$0.dismissed }
	}

	public var hasDismissed: Bool {
		(suggestions ?? []).contains(where: \.dismissed)
	}

	/// Debt and savings is always here while there's an account, because it holds "What each account is".
	public var groups: [Group] {
		Group.allCases.filter { !rows(in: $0).isEmpty || ($0 == .debt && !accountRows.isEmpty) }
	}

	/// A group's own rows. With nothing we're sure of, the others take their place (MIG-1.3).
	public func rows(in group: Group) -> [MigrationSuggestion] {
		let all = all(in: group), sure = all.filter { $0.confidence == .preTicked }
		return group == .bills || sure.isEmpty ? all : sure
	}

	/// The ones behind "2 more to check".
	public func unsure(in group: Group) -> [MigrationSuggestion] {
		let shown = Set(rows(in: group).map(\.key))
		return all(in: group).filter { !shown.contains($0.key) }
	}

	private func all(in group: Group) -> [MigrationSuggestion] {
		visible.filter { Group($0.conversion) == group }
	}

	/// The kinds the Bills group holds (BL-7).
	public var billFilings: Set<BillFiling> { Set(rows(in: .bills).map { $0.filing ?? .bill }) }

	/// Whether the page came with anything selected, whatever the person has unchecked since.
	public var startsWithSome: Bool {
		visible.contains { $0.confidence == .preTicked && !$0.dismissed && $0.blocked == nil }
	}

	private var inOrder: [MigrationSuggestion] {
		Group.allCases.flatMap { rows(in: $0) + unsure(in: $0) }
	}

	public var pending: [PendingAccountType] {
		pendingLabels.sorted { $0.key < $1.key }.map { PendingAccountType(accountId: $0.key, label: $0.value) }
	}

	public func load() async {
		loads += 1
		let turn = loads
		let today = today
		let pending = pending
		let read = await workspace.attempt { session in
			let suggestions = try await session.migrationSuggestions(today: today, accountTypes: pending)
			let tiles = suggestions.contains { $0.conversion == .bill } ? try await Self.tiles(in: session, today: today) : [:]
			return (suggestions, try await session.migrationAccounts(today: today, pending: pending), try await session.appliedMigrations(), tiles)
		}
		guard turn == loads else { return }
		defer { if turn == loads { loaded = turn } }
		let found: [MigrationSuggestion]
		switch read {
		case .success(let options): (found, accountRows, applied, tiles) = options
		case .failure(let error): return failure = LoadFailure(error, loading: .options, after: failure)
		case nil: return
		}
		if found.contains(where: { $0.conversion == .goal }) {
			oldScaleNotice = await workspace.goalList().oldScaleNotice
		}
		guard turn == loads else { return }
		for suggestion in found where suggestion.conversion == .goal && targets[suggestion.key] == nil {
			let field = AmountFieldModel(amount: suggestion.proposal.target ?? 0, style: workspace.numberStyle, reader: workspace.budgetAmountReader)
			if suggestion.proposal.target == nil { field.type("") }
			targets[suggestion.key] = field
			amounts[suggestion.key] = suggestion.proposal.target
			dates[suggestion.key] = suggestion.proposal.targetDate.flatMap { CivilDate.date($0) }
		}
		failure = nil
		suggestions = found
		settleBoxes()
		await reread(edited)
	}

	private nonisolated static func tiles(in session: any BudgetSession, today: String) async throws -> [String: IconChoice] {
		var tiles: [String: IconChoice] = [:]
		for bill in try await session.bills(today: today) { tiles[bill.id] = bill.icon.map(IconChoice.icon) }
		for picture in try await session.billPictures() { tiles[picture.billId] = .image(picture.png) }
		return tiles
	}

	/// The figures of the rows the person changed, for what they changed them to (MIG-2.4).
	private func reread(_ keys: Set<String>) async {
		let items = (suggestions ?? []).filter { keys.contains($0.key) }.map(item)
		guard !items.isEmpty else { return }
		let turn = loads, today = today
		let selection = MigrationSelection(items: items, consentShowGoalsGroup: false, accountTypes: pending)
		switch await workspace.attempt({ try await $0.migrationPreview(selection, today: today) }) {
		case .success(let previewed):
			guard turn == loads else { return }
			let sent = Dictionary(items.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
			for fresh in previewed {
				guard let index = suggestions?.firstIndex(where: { $0.key == fresh.key }), let current = suggestions?[index], item(current) == sent[fresh.key] else { continue }
				suggestions?[index] = fresh
			}
		// Figures that ignore an edit never stay on screen.
		case .failure(let error): failure = LoadFailure(error, loading: .options, after: failure)
		case nil: break
		}
	}

	// MARK: Boxes

	/// MIG-1.4: the ones we're sure of, and whatever the person set. Two that can't go together leave the first.
	private func settleBoxes() {
		ticked = []
		for suggestion in visible where decided[suggestion.key] ?? (suggestion.confidence == .preTicked && !suggestion.dismissed) {
			if isTickable(suggestion) { ticked.insert(suggestion.key) }
		}
	}

	public func isTickable(_ suggestion: MigrationSuggestion) -> Bool {
		guard suggestion.blocked == nil else { return false }
		guard let other = suggestion.blockedBy else { return true }
		return !ticked.contains(other)
	}

	/// The reason an item can't be ticked right now, shown beside it.
	public func blockedReason(_ suggestion: MigrationSuggestion) -> String? {
		if let blocked = suggestion.blocked { return blocked }
		if let other = suggestion.blockedBy, ticked.contains(other) { return UpgradeWords.nameTaken }
		return nil
	}

	public func check(_ suggestion: MigrationSuggestion, _ on: Bool) {
		guard !on || isTickable(suggestion) else { return }
		decided[suggestion.key] = on
		if on { ticked.insert(suggestion.key) } else { ticked.remove(suggestion.key) }
	}

	// MARK: Edits

	/// MIG-11.2: the selected label again changes nothing, and choosing the
	/// detected one removes the pending change.
	public func choose(_ choice: AccountLabelChoice, for row: MigrationAccount) async {
		guard choice.code != row.chosen.label else { return }
		if choice.code == row.detected.label {
			pendingLabels[row.detected.accountId] = nil
		} else {
			pendingLabels[row.detected.accountId] = choice.code
		}
		await load()
	}

	/// (c) The kind the button will set: the user's pick, else the proposal.
	public func kind(for suggestion: MigrationSuggestion) -> CategoryKind {
		kinds[suggestion.key] ?? suggestion.proposal.kind ?? .debtPrincipal
	}

	public func choose(_ kind: CategoryKind, for suggestion: MigrationSuggestion) async {
		guard self.kind(for: suggestion) != kind else { return }
		kinds[suggestion.key] = kind
		edited.insert(suggestion.key)
		await reread([suggestion.key])
	}

	/// The target field changed. The row follows once they stop typing.
	public func targetTyped(_ key: String) {
		typing[key]?.cancel()
		typing[key] = Task {
			guard (try? await Task.sleep(for: .milliseconds(200))) != nil else { return }
			await readTarget(key)
		}
	}

	private func readTarget(_ key: String) async {
		guard let field = targets[key] else { return }
		let text = field.text
		let amount = await field.peek().flatMap { $0 > 0 ? $0 : nil }
		guard field.text == text, amount != amounts[key] else { return }
		amounts[key] = amount
		edited.insert(key)
		await reread([key])
	}

	/// `nil` takes the date off.
	public func setDate(_ date: Date?, for key: String) async {
		dates[key] = date
		edited.insert(key)
		await reread([key])
	}

	/// (d) The name the button will set: what the user typed, else the proposal, else the one it has.
	public func displayName(for suggestion: MigrationSuggestion) -> String {
		displayNames[suggestion.key] ?? suggestion.proposal.displayName ?? suggestion.subjectName
	}

	/// (d) The tile the bill will have.
	public func icon(for suggestion: MigrationSuggestion) -> IconChoice {
		if let icon = icons[suggestion.key] ?? suggestion.proposal.icon { return icon.isEmpty ? .letter : .icon(icon) }
		return tiles[suggestion.subjectId] ?? .letter
	}

	/// The core keeps a picture only from the bill's own editor, so it isn't one of the choices here.
	public func pick(_ icon: IconChoice, for suggestion: MigrationSuggestion) {
		if case .icon(let icon) = icon { icons[suggestion.key] = icon } else { icons[suggestion.key] = "" }
	}

	/// How many of the checked ones still get an icon or a new name, by kind. With none checked it's all of them.
	public var billCounts: (kinds: [BillFiling: Int], icons: Int, names: Int) {
		let all = rows(in: .bills), checked = all.filter { ticked.contains($0.key) }
		let changes = (checked.isEmpty ? all : checked).map { (filing: $0.filing ?? .bill, icon: getsIcon($0), name: getsName($0)) }
		return (
			Dictionary(changes.filter { $0.icon || $0.name }.map { ($0.filing, 1) }, uniquingKeysWith: +),
			changes.filter(\.icon).count,
			changes.filter(\.name).count
		)
	}

	private func getsIcon(_ bill: MigrationSuggestion) -> Bool {
		guard let icon = icons[bill.key] ?? bill.proposal.icon, !icon.isEmpty else { return false }
		return tiles[bill.subjectId] != .icon(icon)
	}

	private func getsName(_ bill: MigrationSuggestion) -> Bool {
		let name = displayName(for: bill).trimmingCharacters(in: .whitespaces)
		return !name.isEmpty && name != bill.subjectName
	}

	/// Whether to say, under a goal, that it still needs a target.
	public func needsTarget(_ key: String) -> Bool {
		guard let missing, missing.key == key, ticked.contains(key), let field = targets[key] else { return false }
		return field.text == missing.text && field.problem == nil
	}

	/// "Don't Suggest Again", or with "Show Dismissed", bringing it back.
	/// Not an undo step (MIG-1.8).
	public func setDismissed(_ suggestion: MigrationSuggestion, _ dismissed: Bool) async {
		let key = suggestion.key
		decided[key] = nil
		opened.remove(key)
		await workspace.change(outsideUndo: true) { try await $0.setMigrationDismissed(key, dismissed: dismissed) }
		await load()
	}

	// MARK: The button

	/// A read-only budget's menu item is off, and the page is never offered.
	public var isReadOnly: Bool { workspace.readOnly != nil }

	/// One suggestion as the core takes it, with everything the person changed.
	private func item(_ suggestion: MigrationSuggestion) -> MigrationItem {
		let key = suggestion.key
		var edits = MigrationEdits(target: nil, targetDate: nil, writeNoteInActual: false, kind: nil, displayName: nil, icon: nil)
		switch suggestion.conversion {
		case .goal:
			edits.target = amounts[key]
			edits.targetDate = dates[key].map { CivilDate.text($0) } ?? ""
			edits.writeNoteInActual = writesNoteInActual.contains(key)
		case .kind:
			edits.kind = kinds[key]
		case .bill:
			let name = displayName(for: suggestion)
			edits.displayName = suggestion.proposal.displayName == nil && name == suggestion.subjectName ? nil : displayNames[key]
			edits.icon = icons[key]
		case .report:
			break
		}
		return MigrationItem(key: key, edits: edits)
	}

	/// The first checked goal with no amount above 0, opened where it is (MIG-4.4).
	private func firstMissingTarget() async -> MissingTarget? {
		for suggestion in inOrder where suggestion.conversion == .goal && ticked.contains(suggestion.key) {
			let key = suggestion.key
			guard let field = targets[key] else { continue }
			if !field.isBlank { amounts[key] = await field.commit().flatMap { $0 > 0 ? $0 : nil } }
			guard field.isBlank || amounts[key] == nil else { continue }
			presses += 1
			return MissingTarget(key: key, text: field.text, press: presses)
		}
		return nil
	}

	/// What the checked rows say they'll do.
	private var checkedProposals: [String: MigrationProposal] {
		Dictionary(visible.filter { ticked.contains($0.key) }.map { ($0.key, $0.proposal) }, uniquingKeysWith: { first, _ in first })
	}

	/// The page's one button. MIG-1.5: everything checked goes in as one command and one undo step.
	/// `false` when there's something to see to first, and then nothing is written.
	@discardableResult
	public func setUp() async -> Bool {
		guard !isApplying, !isReadOnly else { return false }
		guard suggestions != nil, failure == nil else {
			await load()
			return false
		}
		isApplying = true
		defer { isApplying = false }
		// A type changed just before the press is still being read, and the rows here are from before it.
		let seen = checkedProposals
		while loaded != loads {
			await load()
			guard suggestions != nil, failure == nil else { return false }
		}
		problem = nil
		missing = nil
		// The new rows may be checked differently or do something else, and only what the person has seen goes in.
		guard checkedProposals == seen else { return false }
		typing.values.forEach { $0.cancel() }
		if let first = await firstMissingTarget() {
			opened.insert(first.key)
			for group in Group.allCases where unsure(in: group).contains(where: { $0.key == first.key }) { showsUnsure.insert(group) }
			missing = first
			return false
		}
		let chosen = inOrder.filter { ticked.contains($0.key) }
		guard !chosen.isEmpty || !pendingLabels.isEmpty else { return true }
		let selection = MigrationSelection(
			items: chosen.map(item),
			// Checking a goal whose row says it shows the group again, and pressing the button, is the yes (MIG-2.4).
			consentShowGoalsGroup: chosen.contains { $0.hiddenGoalsGroup != nil },
			accountTypes: pending
		)
		let today = today
		let done: Void? = await workspace.change(unsaved: { problem = UpgradeWords.failed(ErrorPresentation.coreMessage($0)) }) {
			try await $0.applyMigration(selection, today: today)
		}
		return done != nil
	}

	// MARK: Revert

	/// The live, non-income groups a goal can go back into (MIG-4.7).
	public func liveGroups() async -> [EnvelopeGroup] {
		let today = today
		guard let month = Month(date: today),
			let sheet = await workspace.report({ try await $0.budgetMonth(month, today: today) }) else { return [] }
		return sheet.groups.filter { !$0.isIncome }
	}

	/// One item's Revert. A kind change or a lost group asks first.
	public func revert(_ key: String, groupID: String? = nil, confirmed: Bool = false) async {
		let today = today
		guard let outcome = await workspace.change({
			try await $0.revertMigration(key: key, groupID: groupID, confirmed: confirmed, today: today)
		}) else { return }
		switch outcome {
		case .reverted(_, let notes):
			revertNotes = notes
			question = nil
			await load()
		case .chooseGroup(let message):
			question = .group(key: key, message: message)
		case .confirmKind(let change, let effects, let replaces):
			question = .kind(key: key, change: change, effects: effects, replaces: replaces)
		}
	}
}

public extension MigrationSuggestion {
	/// A schedule with no name and no payee reads as it does on Bills.
	var shownName: String { subjectName.isEmpty ? filing.map(BillWords.unnamed) ?? "" : subjectName }
}

public extension AppliedMigration {
	var shownName: String? { subjectName ?? filing.map(BillWords.unnamed) }
}
