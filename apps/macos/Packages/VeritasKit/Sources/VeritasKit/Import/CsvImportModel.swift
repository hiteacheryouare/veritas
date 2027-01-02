import Foundation
import Observation
import VeritasCore

/// File, "Import Transactions…" with a CSV, and "Import from Another App…":
/// the column mapper, the account and category steps, the review and the
/// transfer pairs of one CSV file. The core reads the file again on every call
/// and decides every row. This model keeps what the user chose and sends it back.
@MainActor
@Observable
public final class CsvImportModel: Identifiable {
	public enum Source: Equatable {
		/// One account, which the user is looking at.
		case bank(accountID: String, accountName: String)
		/// Mint, Monarch or Copilot, or any file with an account column.
		case app(expected: CsvPreset?)
	}

	public enum Step: Equatable { case mapper, accounts, categories, review, pairs }

	public enum AccountPick: Hashable { case leaveOut, existing(String), create }

	/// A source account's line in the account step. A new account's type has no default (CSV-9.5).
	public struct AccountDraft: Equatable {
		public var pick = AccountPick.leaveOut
		public var name: String
		public var kind: NewAccountKind?

		public var isComplete: Bool {
			switch pick {
			case .leaveOut, .existing: true
			case .create: kind != nil && !name.trimmingCharacters(in: .whitespaces).isEmpty
			}
		}
	}

	public enum CategoryPick: Hashable { case uncategorized, existing(String), create }
	public enum GroupPick: Hashable { case none, existing(String), new }

	/// A source category's line in the category step. A new category needs a group the user chose (D4).
	public struct CategoryDraft: Equatable {
		public var pick = CategoryPick.uncategorized
		public var name: String
		public var group = GroupPick.none
		public var newGroupName = ""

		public var isComplete: Bool {
			guard case .create = pick else { return true }
			guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
			switch group {
			case .none: return false
			case .existing: return true
			case .new: return !newGroupName.trimmingCharacters(in: .whitespaces).isEmpty
			}
		}
	}

	public enum SaveChoice: Hashable { case saveAsNew, update(String) }

	public let fileName: String
	public let source: Source
	public private(set) var step = Step.mapper
	public private(set) var mapper: CsvMapperView?
	public private(set) var mapping: CsvMapping?
	public private(set) var preview: CsvImportPreview?
	/// A value column's value, editable before anything is saved (CSV-4.12).
	public private(set) var value: StatementValueField?
	public private(set) var problem: String?
	public private(set) var isLoading = false
	public private(set) var isApplying = false
	/// How far writing the import has got.
	public let meter = WorkMeter()
	public private(set) var isFinished = false
	public private(set) var isStale = false
	/// The budget's `changeCount` when the review was read.
	@ObservationIgnored private var reviewedAt = 0
	/// The mapping the value was read with. Another one gives another value, so what was typed over the last one goes.
	@ObservationIgnored private var valuedWith: CsvMapping?
	public private(set) var savedMappings: [CsvSavedMapping] = []
	private var startedFromSaved: String?
	public private(set) var names = BudgetNames.empty
	public private(set) var accountDrafts: [AccountDraft] = []
	public private(set) var categoryDrafts: [String: CategoryDraft] = [:]
	public private(set) var picked: [UInt32: ImportRowAction] = [:]
	public private(set) var bills = ImportBillAnswers()
	public private(set) var pairs: [CsvTransferPair] = []
	public var selectedPairs: Set<String> = []
	public var tagExcluded = true
	public var markCleared = true
	public var remember = true
	public var mappingName: String
	public var saveChoice = SaveChoice.saveAsNew

	@ObservationIgnored private let workspace: WorkspaceModel
	@ObservationIgnored private let openYnabImport: @MainActor () -> Void
	@ObservationIgnored private let file: Data
	@ObservationIgnored private let readToday: () -> String
	@ObservationIgnored private var batch = ""
	/// The import was written to the budget, even if the pairs step was left open.
	public private(set) var wroteImport = false
	@ObservationIgnored private var refreshTask: Task<Void, Never>?
	@ObservationIgnored private var generation = 0
	@ObservationIgnored private let debounce: Duration

	public init(workspace: WorkspaceModel, file: Data, fileName: String, source: Source, today: @autoclosure @escaping () -> String = WorkspaceModel.today(), debounce: Duration = .milliseconds(200), openYnabImport: (@MainActor () -> Void)? = nil) {
		self.workspace = workspace
		self.openYnabImport = openYnabImport ?? { workspace.closeCsvSheetForYnabImport() }
		self.debounce = debounce
		self.file = file
		self.fileName = fileName
		self.source = source
		readToday = today
		mappingName = CsvWords.defaultMappingName(fileName: fileName, source: source)
	}

	public nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }
	public var format: MoneyFormat { workspace.format }
	private var today: String { readToday() }

	public var targetAccountName: String? {
		if case .bank(_, let name) = source { name } else { nil }
	}

	private var targetAccountID: String? {
		if case .bank(let id, _) = source { id } else { nil }
	}

	/// The file goes into an account whose balance is its value, so the value roles are offered (CSV-4.12).
	public private(set) var targetIsValued = false

	public var roles: [CsvRole] {
		let offersValue = targetIsValued || mapping?.roles.contains { $0.map(CsvWords.valueRoles.contains) ?? false } == true
		return offersValue ? CsvWords.roles + CsvWords.valueRoles : CsvWords.roles
	}

	private var expectedPreset: CsvPreset? {
		if case .app(let expected) = source { expected } else { nil }
	}

	/// CSV-9.7: the dedicated import reads a YNAB register whole. This sheet closes, then File, "Import from YNAB…" opens.
	public func importFromYnabInstead() {
		openYnabImport()
	}

	// MARK: Mapper

	public func load() async {
		names = await workspace.budgetNames()
		if let target = targetAccountID {
			let today = today
			targetIsValued = (try? await workspace.quietly { try await $0.assetValueStatus(target, today: today) })??.eligible ?? false
		}
		savedMappings = (try? await workspace.quietly { try await $0.csvSavedMappings() }) ?? []
		await refreshMapper(mapping: nil, startFromSaved: nil)
		if case .saved(let id, _)? = mapper?.proposal { startedFromSaved = id }
	}

	private func refreshMapper(mapping: CsvMapping?, startFromSaved: String?) async {
		isLoading = true
		problem = nil
		defer { isLoading = false }
		let request = CsvMapperRequest(
			file: file, mapping: mapping, startFromSavedId: startFromSaved, expectedPreset: expectedPreset,
			targetAccountId: targetAccountID, tagExcluded: tagExcluded, today: today
		)
		do {
			guard let view = try await workspace.quietly({ try await $0.csvMapper(request) }) else { return }
			mapper = view
			self.mapping = view.mapping
		} catch {
			problem = message(for: error, fallback: CsvWords.unreadable)
		}
	}

	/// Changes one setting and asks the core to read the file again under it.
	public func edit(_ change: (inout CsvMapping) -> Void) async {
		guard var next = mapping else { return }
		change(&next)
		await refreshMapper(mapping: next, startFromSaved: nil)
	}

	/// A role has one column and a column has one role (CSV-3.2), so a role moves.
	public func setRole(_ role: CsvRole?, forColumn column: Int) async {
		await edit { mapping in
			guard mapping.roles.indices.contains(column) else { return }
			if let role {
				for other in mapping.roles.indices where mapping.roles[other] == role { mapping.roles[other] = nil }
			}
			mapping.roles[column] = role
			if !mapping.hasSingleAmount { mapping.reverseSigns = false }
		}
	}

	public func start(from saved: CsvSavedMapping) async {
		startedFromSaved = saved.id
		await refreshMapper(mapping: nil, startFromSaved: saved.id)
	}

	public func toggleTagExcluded(_ on: Bool) async {
		tagExcluded = on
		await refreshMapper(mapping: mapping, startFromSaved: nil)
	}

	/// Saved mappings a file without a header can use: the same number of columns (CSV-6.3).
	public var savedForHeaderless: [CsvSavedMapping] {
		guard let mapper, mapping?.hasHeader == false else { return [] }
		return savedMappings.filter { Int($0.columnCount) == mapper.columns.count }
	}

	public var hasExcludedColumn: Bool { mapping?.roles.contains(.excluded) == true }
	public var hasAccountColumn: Bool { mapping?.roles.contains(.account) == true }
	public var hasCategoryColumn: Bool { mapping?.roles.contains(.category) == true }

	public var canContinueFromMapper: Bool {
		guard let mapper else { return false }
		return mapper.ready && !isLoading && problem == nil
	}

	public func continueFromMapper() async {
		guard canContinueFromMapper else { return }
		accountDrafts = []
		categoryDrafts = [:]
		picked = [:]
		bills = ImportBillAnswers()
		guard await refreshPreview() else { return }
		step = steps.first { $0 != .mapper } ?? .review
	}

	// MARK: Account and category steps

	/// The steps this file goes through, in order.
	public var steps: [Step] {
		var all: [Step] = [.mapper]
		if hasAccountColumn { all.append(.accounts) }
		if hasCategoryColumn { all.append(.categories) }
		all.append(.review)
		return all
	}

	public func back() {
		guard let at = steps.firstIndex(of: step), at > 0 else { return }
		step = steps[at - 1]
		problem = nil
	}

	public func next() {
		guard canGoNext, let at = steps.firstIndex(of: step), at + 1 < steps.count else { return }
		step = steps[at + 1]
		problem = nil
	}

	public var canGoNext: Bool {
		guard preview != nil, !isStale else { return false }
		switch step {
		case .accounts: return accountsReady
		case .categories: return categoriesReady
		case .mapper, .review, .pairs: return false
		}
	}

	public var accountsReady: Bool {
		accountDrafts.allSatisfy(\.isComplete) && accountDrafts.contains { $0.pick != .leaveOut }
	}

	public var categoriesReady: Bool { categoryDrafts.values.allSatisfy(\.isComplete) }

	public func setAccount(_ index: Int, pick: AccountPick) {
		guard accountDrafts.indices.contains(index) else { return }
		accountDrafts[index].pick = pick
		changed()
	}

	public func setAccountName(_ index: Int, _ name: String) {
		guard accountDrafts.indices.contains(index) else { return }
		accountDrafts[index].name = name
		changed()
	}

	public func setAccountKind(_ index: Int, _ kind: NewAccountKind?) {
		guard accountDrafts.indices.contains(index) else { return }
		accountDrafts[index].kind = kind
		changed()
	}

	public func acceptExactAccountMatches() {
		guard let preview else { return }
		for (index, line) in preview.accounts.enumerated() where accountDrafts.indices.contains(index) {
			if let proposed = line.proposed, accountDrafts[index].pick == .leaveOut {
				accountDrafts[index].pick = .existing(proposed.accountId)
			}
		}
		changed()
	}

	public var hasAccountProposals: Bool {
		preview?.accounts.enumerated().contains { index, line in
			line.proposed != nil && accountDrafts.indices.contains(index) && accountDrafts[index].pick == .leaveOut
		} == true
	}

	public func setCategory(_ text: String, pick: CategoryPick) {
		guard categoryDrafts[text] != nil else { return }
		categoryDrafts[text]?.pick = pick
		changed()
	}

	public func setCategoryName(_ text: String, _ name: String) {
		categoryDrafts[text]?.name = name
		changed()
	}

	public func setCategoryGroup(_ text: String, _ group: GroupPick) {
		categoryDrafts[text]?.group = group
		changed()
	}

	public func setNewGroupName(_ text: String, _ name: String) {
		categoryDrafts[text]?.newGroupName = name
		changed()
	}

	public func acceptExactCategoryMatches() {
		guard let preview else { return }
		for line in preview.categories {
			if let proposed = line.proposed, categoryDrafts[line.text]?.pick == .uncategorized {
				categoryDrafts[line.text]?.pick = .existing(proposed.categoryId)
			}
		}
		changed()
	}

	public var hasCategoryProposals: Bool {
		preview?.categories.contains { $0.proposed != nil && categoryDrafts[$0.text]?.pick == .uncategorized } == true
	}

	/// D4: one explicit button, never a default. A line named like the opening-balance category stays as it is, because the core refuses that name.
	/// A line with an exact match stays too: that category exists, so the match is the one-click answer.
	public func createRemainingInImportedGroup() {
		guard let preview else { return }
		for line in preview.categories where categoryDrafts[line.text]?.pick == .uncategorized {
			guard !CsvWords.isOpeningBalanceName(line.text), line.proposed == nil else { continue }
			categoryDrafts[line.text]?.pick = .create
			categoryDrafts[line.text]?.name = line.text.trimmingCharacters(in: .whitespaces)
			categoryDrafts[line.text]?.group = .new
			categoryDrafts[line.text]?.newGroupName = CsvWords.importedGroup
		}
		changed()
	}

	public var hasRemainingCategories: Bool {
		preview?.categories.contains {
			categoryDrafts[$0.text]?.pick == .uncategorized && !CsvWords.isOpeningBalanceName($0.text) && $0.proposed == nil
		} == true
	}

	/// Groups a new category can go in. An income group makes it an income category, an expense group an expense one (CSV-7.2).
	public var groupTargets: [EnvelopeGroup] { names.categoryGroups.filter { !$0.hidden } }

	/// Every category a line can be mapped to, by group. Hidden ones and the opening-balance category are never offered (CSV-7.1.3).
	public var categoryTargets: [(group: String, categories: [EnvelopeRow])] {
		names.categoryGroups.filter { !$0.hidden }.compactMap { group in
			let usable = group.envelopes.filter { !$0.hidden && !CsvWords.isOpeningBalanceName($0.name) }
			return usable.isEmpty ? nil : (group.name, usable)
		}
	}

	public var openAccounts: [AccountDetail] { names.openAccounts }

	private func changed() {
		generation += 1
		isStale = true
		problem = nil
		refreshTask?.cancel()
		let delay = debounce
		refreshTask = Task { [weak self] in
			try? await Task.sleep(for: delay)
			guard !Task.isCancelled else { return }
			await self?.refreshPreview()
		}
	}

	/// Waits for the recount after the last change.
	public func settle() async {
		await refreshTask?.value
		if isStale { await refreshPreview() }
	}

	private var accountChoices: [CsvAccountChoice] {
		accountDrafts.map { draft in
			switch draft.pick {
			case .leaveOut: .leaveOut
			case .existing(let id): .existing(accountId: id)
			case .create:
				if let kind = draft.kind, draft.isComplete {
					.create(name: draft.name.trimmingCharacters(in: .whitespaces), kind: kind)
				} else {
					.leaveOut
				}
			}
		}
	}

	private var categoryEntries: [CsvCategoryEntry] {
		(preview?.categories ?? []).compactMap { line in
			guard let draft = categoryDrafts[line.text] else { return nil }
			switch draft.pick {
			case .uncategorized:
				return nil
			case .existing(let id):
				return CsvCategoryEntry(text: line.text, choice: .existing(categoryId: id))
			case .create:
				guard draft.isComplete else { return nil }
				let group: CsvGroupChoice? = switch draft.group {
				case .none: nil
				case .existing(let id): .existing(groupId: id)
				case .new: .new(name: draft.newGroupName.trimmingCharacters(in: .whitespaces))
				}
				return group.map {
					CsvCategoryEntry(text: line.text, choice: .create(name: draft.name.trimmingCharacters(in: .whitespaces), group: $0))
				}
			}
		}
	}

	private var importRequest: CsvImportRequest? {
		guard let mapping else { return nil }
		return CsvImportRequest(
			file: file, fileName: fileName, mapping: mapping, tagExcluded: tagExcluded, targetAccountId: targetAccountID,
			accounts: accountChoices, categories: categoryEntries, today: today
		)
	}

	/// Asks the core for the plan under what the user has chosen. False when it was refused.
	@discardableResult
	private func refreshPreview() async -> Bool {
		guard let request = importRequest else { return false }
		generation += 1
		let mine = generation
		isLoading = true
		problem = nil
		defer { if mine == generation { isLoading = false } }
		let change = workspace.changeCount
		do {
			guard let shown = try await review(request, isOvertaken: { mine != self.generation }) else { return false }
			guard mine == generation else { return false }
			if shown.statementValue != preview?.statementValue {
				let last = valuedWith == request.mapping ? value : nil
				value = shown.statementValue.map { StatementValueField(review: $0, style: workspace.numberStyle, today: today).keepingTyped(from: last) }
			}
			valuedWith = request.mapping
			preview = shown
			reviewedAt = change
			adopt(shown)
			isStale = false
			return true
		} catch {
			guard mine == generation else { return false }
			problem = message(for: error, fallback: CsvWords.unreadable)
			return false
		}
	}

	/// The core refuses the whole review for one choice the budget no longer allows, such as a link to a transaction
	/// that was deleted. The rows are then read without any, to see which choices still can be made.
	private func review(_ request: CsvImportRequest, isOvertaken: () -> Bool) async throws -> CsvImportPreview? {
		let choices = importChoices
		do {
			return try await workspace.quietly { try await $0.csvImportPreview(request, choices: choices) }
		} catch let refusal as FfiError where refusal.isInvalid && !choices.isEmpty {
			guard let bare = try await workspace.quietly({ try await $0.csvImportPreview(request, choices: []) }), !isOvertaken() else { return nil }
			let (rows, before) = (bare.rows.map(\.row), (picked, bills))
			keepAllowed(rows)
			let kept = bills.choices(rows, picked: picked).sorted { $0.row < $1.row }
			guard kept != choices else { throw refusal }
			do {
				let shown = try await workspace.quietly { try await $0.csvImportPreview(request, choices: kept) }
				if shown != nil, !isOvertaken() { problem = ImportWords.changedSinceReview }
				return shown
			} catch {
				(picked, bills) = before
				throw error
			}
		}
	}

	private func keepAllowed(_ rows: [ImportPreviewRow]) {
		let allowed = Dictionary(uniqueKeysWithValues: rows.map { ($0.index, $0.allowedActions) })
		picked = picked.filter { allowed[$0.key]?.contains($0.value) == true }
		bills.keep(rows)
	}

	/// Keeps the user's choices through a recount, and starts a new line at its default.
	private func adopt(_ shown: CsvImportPreview) {
		if accountDrafts.count != shown.accounts.count {
			accountDrafts = shown.accounts.map { AccountDraft(name: $0.name) }
		}
		var drafts: [String: CategoryDraft] = [:]
		for line in shown.categories {
			drafts[line.text] = categoryDrafts[line.text] ?? CategoryDraft(name: line.text.trimmingCharacters(in: .whitespaces))
		}
		categoryDrafts = drafts
		keepAllowed(shown.rows.map(\.row))
	}

	// MARK: Review

	public var needsChoice: [CsvPreviewRow] { preview?.rows ?? [] }

	public func action(for row: ImportPreviewRow) -> ImportRowAction {
		picked[row.index] ?? row.defaultAction
	}

	public func choose(_ action: ImportRowAction, for row: ImportPreviewRow) {
		guard row.allowedActions.contains(action) else { return }
		if action == row.defaultAction, row.interest?.asks != true { picked[row.index] = nil } else { picked[row.index] = action }
		changed()
	}

	public func isIncluded(_ row: ImportPreviewRow) -> Bool { action(for: row) == row.including }

	public func include(_ row: ImportPreviewRow, _ included: Bool) { choose(included ? row.including : .skip, for: row) }

	public var interestWords: InterestWords { InterestWords(workspace) }

	public func waitingInterest(for row: ImportPreviewRow) -> InterestEntry? {
		guard case .bank(let accountID, _) = source else { return nil }
		return workspace.waitingInterest(accountID, for: row.interest)
	}

	/// What "Is this the interest?" is set to. A possible match starts on nothing.
	public func interestChoice(for row: ImportPreviewRow) -> ImportRowAction? {
		row.interest?.asks == true ? picked[row.index] : action(for: row)
	}

	public func answer(_ bills: ImportBillAnswers) {
		self.bills = bills
		changed()
	}

	public var importChoices: [ImportChoice] {
		bills.choices(preview?.rows.map(\.row) ?? [], picked: picked).sorted { $0.row < $1.row }
	}

	public var added: Int { Int(preview?.summary.added ?? 0) }
	public var linked: Int { Int(preview?.summary.linked ?? 0) }
	public var linkedToImported: Int { Int(preview?.summary.linkedToImported ?? 0) }

	/// The core's "This file is already imported. …", while the value field
	/// still holds what the file gave it.
	public var alreadyImportedLine: String? {
		guard let line = preview?.alreadyImported, value?.isAsFiled ?? true else { return nil }
		return line
	}

	public var canApply: Bool {
		guard step == .review, preview != nil, !isApplying, !isStale, workspace.readOnly == nil else { return false }
		guard needsChoice.allSatisfy({ action(for: $0.row) != .add || bills.isReady($0.row) }) else { return false }
		if needsChoice.contains(where: { $0.row.interest?.asks == true && picked[$0.row.index] == nil }) { return false }
		if alreadyImportedLine != nil { return false }
		return added + linked > 0 || value != nil
	}

	// MARK: Remembering the mapping (CSV-6.4)

	/// The saved mapping this import started from, when the user changed it.
	public var changedSaved: CsvSavedMapping? {
		guard let id = startedFromSaved, let saved = savedMappings.first(where: { $0.id == id }), saved.mapping != mapping else { return nil }
		return saved
	}

	/// Nothing to offer when the saved mapping was used as it is.
	public var offersRemember: Bool {
		guard let id = startedFromSaved, let saved = savedMappings.first(where: { $0.id == id }) else { return true }
		return saved.mapping != mapping
	}

	// MARK: Apply and pairs

	/// Stops the import being written, and the budget stays as it was.
	public func stopApplying() {
		if isApplying { meter.stop() }
	}

	/// True when the import was written. The sheet stays on the pairs step when the file has some.
	@discardableResult
	public func apply() async -> Bool {
		guard canApply else { return false }
		let applied = await meter.measure(write)
		if meter.isStopped { problem = nil }
		return applied
	}

	private func write() async -> Bool {
		isApplying = true
		problem = nil
		defer { isApplying = false }
		batch = "csv-\(UUID().uuidString)"
		guard let command = await workspace.checked({ await importing() }, by: reviewIfChanged), problem == nil, !isStale, reviewedAt == workspace.changeCount else { return false }
		guard await workspace.performImport(command, inline: { problem = $0 }) else { return false }
		wroteImport = true
		await rememberMapping()
		if case .importCsv(let request, _, _, _, _) = command { await loadPairs(request) }
		if pairs.isEmpty { isFinished = true } else { step = .pairs }
		return true
	}

	/// The import as it stands, or `nil` with `problem` set when there's nothing to import.
	private func importing() async -> Command? {
		var stated: ImportValue?
		switch await value?.outcome() ?? .none {
		case .none: break
		case .value(let found): stated = found
		case .problem(let message):
			problem = message
			return nil
		}
		guard stated != nil || added + linked > 0 else {
			problem = problem ?? "Enter the account's value, or choose rows to import."
			return nil
		}
		return importRequest.map { .importCsv(request: $0, choices: importChoices, markCleared: markCleared, batch: batch, value: stated) }
	}

	/// The core finds matches as the budget is when it imports, so a review that isn't the one on screen is shown instead.
	private func reviewIfChanged() async {
		guard isStale || workspace.changeCount != reviewedAt else { return }
		let shown = preview
		guard await refreshPreview(), preview != shown else { return }
		problem = ImportWords.changedSinceReview
	}

	private func rememberMapping() async {
		guard remember, offersRemember, let mapping else { return }
		let name = mappingName.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !name.isEmpty else { return }
		var replace: String?
		if case .update(let id) = saveChoice { replace = id }
		let request = CsvSaveMappingRequest(replaceId: replace, name: name, file: file, mapping: mapping, accountId: targetAccountID)
		do {
			_ = try await workspace.quietly { try await $0.saveCsvMapping(request) }
		} catch {
			let unreadable = (try? await workspace.quietly { try await $0.csvMappingsUnreadable() }) ?? nil
			workspace.alert = ErrorAlert(
				title: CsvWords.mappingNotSavedTitle,
				message: unreadable == true ? CsvWords.mappingNotSavedUnreadable : message(for: error, fallback: CsvWords.mappingNotSaved)
			)
		}
	}

	private func loadPairs(_ request: CsvImportRequest) async {
		let pairsRequest = CsvPairsRequest(batch: batch, file: file, mapping: request.mapping, tagExcluded: request.tagExcluded, today: today)
		pairs = (try? await workspace.quietly { try await $0.csvTransferPairs(pairsRequest) }) ?? []
		selectedPairs = []
	}

	public static func key(_ pair: CsvTransferPair) -> String { "\(pair.first.transactionId)|\(pair.second.transactionId)" }

	public func togglePair(_ pair: CsvTransferPair) {
		let key = Self.key(pair)
		if selectedPairs.contains(key) { selectedPairs.remove(key) } else { selectedPairs.insert(key) }
	}

	public var canMakeTransfers: Bool { !selectedPairs.isEmpty && !isApplying && workspace.readOnly == nil }

	/// Links the ticked pairs, all or none (CSV-10.3). A failure keeps the list so the user can look again.
	public func makeSelectedTransfers() async {
		guard canMakeTransfers else { return }
		isApplying = true
		problem = nil
		defer { isApplying = false }
		let chosen = pairs.filter { selectedPairs.contains(Self.key($0)) }
		let command = Command.makeTransfers(pairs: chosen.map { TransferPairIds(first: $0.first.transactionId, second: $0.second.transactionId) })
		guard await workspace.perform(command, inline: { problem = $0 }) else { return }
		pairs.removeAll { selectedPairs.contains(Self.key($0)) }
		selectedPairs = []
		if pairs.isEmpty { isFinished = true }
	}

	/// The per-pair "Make transfer" of CSV-10.3.
	public func makeTransfer(_ pair: CsvTransferPair) async {
		selectedPairs = [Self.key(pair)]
		await makeSelectedTransfers()
	}

	public func finish() { isFinished = true }

	private func message(for error: any Error, fallback: String) -> String {
		if case .inline(let text) = ErrorPresentation(error) { text } else { fallback }
	}
}

extension CsvMapping {
	/// One signed amount column: the only layout "Reverse the signs" applies to (CSV-4.7).
	public var hasSingleAmount: Bool {
		roles.contains(.amount) && !roles.contains(.debit) && !roles.contains(.credit) && !roles.contains(.direction)
	}
}
