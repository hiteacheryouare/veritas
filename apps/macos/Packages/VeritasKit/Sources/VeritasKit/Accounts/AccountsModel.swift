import Foundation
import Observation
import VeritasCore

/// The account list (R-ACC-1): on budget, off budget, then closed, each with
/// cleared, uncleared and total balances.
@MainActor
@Observable
public final class AccountsModel {
	public private(set) var list: AccountList?
	public private(set) var totals: AccountTotals?
	/// Off-budget accounts the core treats as loans, with their terms (R-DEBT-1).
	public private(set) var loans: [String: LoanTerms] = [:]
	/// Accounts that can become a gift or transit card (WAL-5.3).
	public private(set) var canBecomeCard: Set<String> = []
	/// The confirm ST-11.6 asks for before an account changes side. Nothing is
	/// written until `confirmFlip()`.
	public private(set) var flipConfirm: OffBudgetFlipConfirm?
	/// Where savings' interest goes once the account is on budget (INT-6.12).
	public var flipCategoryID: String?
	/// Why the core wouldn't move it. The confirm stays up.
	public private(set) var flipProblem: String?
	@ObservationIgnored private var isFlipping = false

	/// Why the figures on this page couldn't be read, until a read works.
	public private(set) var failure: LoadFailure?

	@ObservationIgnored public let workspace: WorkspaceModel

	public init(workspace: WorkspaceModel) {
		self.workspace = workspace
	}

	public var format: MoneyFormat { workspace.format }
	public var isReadOnly: Bool { workspace.readOnly != nil }

	public func load() async {
		let today = WorkspaceModel.today()
		switch await workspace.attempt({ (try await $0.accounts(), try await $0.accountTotals(today: today)) }) {
		case .success((let list, let totals)):
			self.list = list
			self.totals = totals
			failure = nil
		case .failure(let error):
			failure = LoadFailure(error, loading: .accounts, after: failure)
			return
		case nil:
			return
		}
		if let choices = await workspace.report({ try await $0.cardChoices() }) { canBecomeCard = Set(choices.canBecomeCard) }
		guard workspace.canPlanTransfers else { return }
		var found: [String: LoanTerms] = [:]
		for account in offBudget {
			let id = account.id
			if let terms = await workspace.report({ try await $0.loanTerms(id) }) ?? nil { found[id] = terms }
		}
		loans = found
	}

	/// How each open account with an interest rate that isn't a loan adds its interest, by ID.
	public var savingsInterest: [String: InterestPosting] {
		Dictionary((workspace.interest?.savings ?? []).map { ($0.accountId, $0.posting) }) { first, _ in first }
	}

	public var canSetLoanTerms: Bool { workspace.canPlanTransfers }

	public func loanTermsEditor(_ terms: LoanTerms? = nil) -> LoanTermsModel {
		LoanTermsModel(workspace: workspace, terms: terms)
	}

	public var onBudget: [AccountDetail] { list?.accounts.filter { !$0.closed && !$0.offBudget } ?? [] }
	public var offBudget: [AccountDetail] { list?.accounts.filter { !$0.closed && $0.offBudget } ?? [] }
	public var closed: [AccountDetail] { list?.accounts.filter(\.closed) ?? [] }
	public var open: [AccountDetail] { list?.accounts.filter { !$0.closed } ?? [] }

	public func account(_ id: String) -> AccountDetail? {
		list?.accounts.first { $0.id == id }
	}

	@discardableResult
	public func create(name: String, kind: NewAccountKind, startingBalance: Int64, loan: LoanTerms? = nil, savingsRate: InterestRateDraft? = nil) async -> Bool {
		let account = NewAccount(name: name, kind: kind, startingBalance: startingBalance, savingsRate: savingsRate)
		guard let loan else { return await run(.createAccount(account: account)) }
		return await createLoan(account, terms: loan) != nil
	}

	/// The new loan's id, or `nil` when it couldn't be added.
	public func createLoan(_ account: NewAccount, terms: LoanTerms) async -> String? {
		await workspace.change { try await $0.createAccount(account, loan: terms) }
	}

	@discardableResult
	public func rename(_ id: String, to name: String) async -> Bool {
		await run(.renameAccount(accountId: id, name: name))
	}

	/// Up or down among the accounts it's listed with.
	public func move(_ id: String, by step: Int) async {
		guard let account = account(id) else { return }
		let siblings = account.closed ? closed : (account.offBudget ? offBudget : onBudget)
		guard let index = siblings.firstIndex(where: { $0.id == id }), siblings.indices.contains(index + step) else { return }
		let after = index + step + (step > 0 ? 1 : 0)
		let before = siblings.indices.contains(after) ? siblings[after].id : nil
		await run(.moveAccount(accountId: id, beforeAccountId: before))
	}

	/// Puts an open account between two of its siblings, the way a sidebar drag
	/// leaves it. With no `next` it goes straight after `previous`.
	public func place(_ id: String, after previous: String?, before next: String?) async {
		if list == nil { await load() }
		guard let account = account(id), !account.closed else { return }
		if let next {
			await run(.moveAccount(accountId: id, beforeAccountId: next))
			return
		}
		let siblings = (account.offBudget ? offBudget : onBudget).filter { $0.id != id }
		guard let previous, let index = siblings.firstIndex(where: { $0.id == previous }) else { return }
		let before = siblings.indices.contains(index + 1) ? siblings[index + 1].id : nil
		await run(.moveAccount(accountId: id, beforeAccountId: before))
	}

	public func canMove(_ id: String, by step: Int) -> Bool {
		guard let account = account(id) else { return false }
		let siblings = account.closed ? closed : (account.offBudget ? offBudget : onBudget)
		guard let index = siblings.firstIndex(where: { $0.id == id }) else { return false }
		return siblings.indices.contains(index + step)
	}

	/// ST-11.6: moves the account to the other side of the budget. The flip
	/// reclassifies all of history, so it asks first, and is written at once
	/// only when nothing would change.
	public func requestFlip(_ id: String) async {
		if waitingInterest(id) != nil, let account = account(id) {
			(flipCategoryID, flipProblem) = (nil, nil)
			flipConfirm = OffBudgetFlipConfirm(waitingOn: account)
			return
		}
		guard let preview = await flipPreview(id) else { return }
		if preview.needsConfirm {
			flipCategoryID = preview.interest?.categoryId
			flipProblem = nil
			flipConfirm = OffBudgetFlipConfirm(preview, format: format)
		} else {
			await run(.setAccountOffBudget(accountId: id, offBudget: preview.toOffBudget))
		}
	}

	/// The oldest interest an account waits on, which is answered before the account closes or moves.
	public func waitingInterest(_ id: String) -> InterestEntry? {
		workspace.interest?.accounts.first { $0.accountId == id }?.waiting.first
	}

	/// The confirm again, once an answer about interest has changed what the move does.
	public func refreshFlip() async {
		guard let shown = flipConfirm, waitingInterest(shown.accountID) == nil else { return }
		let id = shown.accountID, today = WorkspaceModel.today()
		let found = await workspace.attempt { try await $0.offBudgetFlipPreview(id, today: today) }
		guard flipConfirm == shown else { return }
		if case .failure(let error)? = found {
			if case .inline(let message) = ErrorPresentation(error) { flipProblem = message } else { workspace.present(error) }
		}
		guard case .success(let preview)? = found else { return }
		flipProblem = nil
		guard preview.toOffBudget == shown.toOffBudget else { return cancelFlip() }
		if flipCategoryID == nil { flipCategoryID = preview.interest?.categoryId }
		flipConfirm = OffBudgetFlipConfirm(preview, format: format)
	}

	/// Interest that becomes income needs an envelope to go to.
	public var flipNeedsEnvelope: Bool { flipConfirm?.interest != nil && flipCategoryID == nil }
	/// Whether the confirm says what the move does, which it can't while interest waits.
	public var canFlip: Bool { flipConfirm.map { $0.effectsHeading != nil && waitingInterest($0.accountID) == nil } == true && !flipNeedsEnvelope }

	/// Writes what the sheet showed, if the core still says the same. Undo can
	/// run while the sheet is open, so the preview is asked again. A changed
	/// answer replaces the sheet and writes nothing, and a flip the account has
	/// already had is dropped. The sheet is checked again after the wait, so a
	/// second Confirm or a Cancel during it is not overridden.
	public func confirmFlip(having read: LinesToRead) async {
		guard let shown = flipConfirm, !isFlipping, canFlip else { return }
		if shown.linesToRead.hasNew(since: read) {
			shown.linesToRead.stops(read)
			return
		}
		isFlipping = true
		defer { isFlipping = false }
		guard let preview = await flipPreview(shown.accountID), flipConfirm == shown else { return }
		guard preview.toOffBudget == shown.toOffBudget else {
			flipConfirm = nil
			return
		}
		if preview.needsConfirm {
			let current = OffBudgetFlipConfirm(preview, format: format)
			if current != shown {
				flipConfirm = current
				current.linesToRead.stops(read)
				return
			}
		}
		flipProblem = nil
		guard !shown.linesToRead.stops(read) else { return }
		let command = Command.setAccountOffBudget(accountId: shown.accountID, offBudget: shown.toOffBudget, interestCategoryId: preview.interest == nil ? nil : flipCategoryID)
		guard await workspace.perform(command, inline: { flipProblem = $0 }) else { return }
		if flipConfirm?.accountID == shown.accountID { flipConfirm = nil }
		await load()
	}

	private func flipPreview(_ id: String) async -> OffBudgetFlipPreview? {
		let today = WorkspaceModel.today()
		return await workspace.report { try await $0.offBudgetFlipPreview(id, today: today) }
	}

	public func cancelFlip() {
		flipConfirm = nil
	}

	@discardableResult
	public func setNote(_ id: String, _ text: String) async -> Bool {
		await run(.setAccountNote(accountId: id, text: text))
	}

	public func setGroup(_ id: String, _ group: String?) async {
		await run(.setAccountGroup(accountId: id, groupId: group))
	}

	/// Actual's close (docs/actual-format.md): a balance moves to `transferTo`,
	/// categorized only when the money leaves the budget.
	@discardableResult
	public func close(_ id: String, transferTo: String?, category: String?, finalInterest: Int64? = nil, inline: ((String) -> Void)? = nil) async -> Bool {
		guard waitingInterest(id) == nil else { return false }
		let command = Command.closeAccount(accountId: id, transferToAccountId: transferTo, categoryId: category, finalInterest: finalInterest)
		guard let inline else { return await run(command) }
		let done = await workspace.perform(command, inline: inline)
		if done { await load() }
		return done
	}

	/// VAL-2.6: a valued account with a balance closes on a stated value,
	/// written in the close's undo step. The core's refusal shows inline.
	@discardableResult
	public func closeValued(_ id: String, date: String, value: Int64, inline: (String) -> Void) async -> Bool {
		let done = await workspace.perform(.closeValuedAccount(accountId: id, date: date, value: value, today: WorkspaceModel.today()), inline: inline)
		if done { await load() }
		return done
	}

	/// This month's spending envelopes, for a close that takes money off budget, or its income envelopes.
	public func envelopes(income: Bool = false) async -> [EnvelopeGroup] {
		let month = Month(date: WorkspaceModel.today()) ?? Month(year: 2026, month: 1)
		return await workspace.budgetMonth(month)?.groups.filter { $0.isIncome == income && !$0.hidden } ?? []
	}

	public func reopen(_ id: String) async {
		await run(.reopenAccount(accountId: id))
	}

	/// Whether closing into `destination` takes the money off budget, so the
	/// close sheet asks for a category.
	public func closingNeedsCategory(_ id: String, into destination: String?) -> Bool {
		guard let account = account(id), let destination, let target = self.account(destination) else { return false }
		return !account.offBudget && target.offBudget
	}

	@discardableResult
	private func run(_ command: Command) async -> Bool {
		let done = await workspace.perform(command)
		if done { await load() }
		return done
	}
}

/// Payees (R-ACC-5): rename, merge into one, favorite, and whether the payee
/// learns its category.
@MainActor
@Observable
public final class PayeesModel {
	public private(set) var payees: [PayeeDetail] = []
	public var selection: Set<String> = []
	public var search = ""

	@ObservationIgnored let workspace: WorkspaceModel

	public init(workspace: WorkspaceModel) {
		self.workspace = workspace
	}

	public var isReadOnly: Bool { workspace.readOnly != nil }

	public func load() async {
		if let payees = await workspace.report({ try await $0.payees() }) { self.payees = payees }
	}

	public var shown: [PayeeDetail] {
		let query = search.trimmingCharacters(in: .whitespaces)
		guard !query.isEmpty else { return payees }
		return payees.filter { $0.name.localizedCaseInsensitiveContains(query) }
	}

	/// Transfer payees are the accounts themselves and aren't merged or renamed.
	public var mergeable: [PayeeDetail] {
		payees.filter { selection.contains($0.id) && $0.transferAccountId == nil }
	}

	@discardableResult
	public func rename(_ id: String, to name: String) async -> Bool {
		await run(.renamePayee(payeeId: id, name: name))
	}

	public func merge(into target: String) async {
		let others = mergeable.map(\.id).filter { $0 != target }
		guard !others.isEmpty else { return }
		if await run(.mergePayees(targetPayeeId: target, payeeIds: others)) { selection = [target] }
	}

	public func setFavorite(_ id: String, _ favorite: Bool) async {
		await run(.setPayeeFavorite(payeeId: id, favorite: favorite))
	}

	public func setLearnCategories(_ id: String, _ learn: Bool) async {
		await run(.setPayeeLearnCategories(payeeId: id, learn: learn))
	}

	@discardableResult
	private func run(_ command: Command) async -> Bool {
		let done = await workspace.perform(command)
		if done { await load() }
		return done
	}
}

/// Reconcile (R-ACC-3): the statement balance against what's cleared, then
/// lock it, or add Actual's adjustment for the difference.
@MainActor
@Observable
public final class ReconcileModel {
	public let accountID: String
	public private(set) var statementBalance: Int64?
	public private(set) var result: Reconciliation?

	@ObservationIgnored let workspace: WorkspaceModel

	public init(workspace: WorkspaceModel, accountID: String) {
		self.workspace = workspace
		self.accountID = accountID
	}

	public var isBalanced: Bool { result?.difference == 0 }

	public func check(_ statement: Int64) async {
		statementBalance = statement
		await refresh()
	}

	public func refresh() async {
		guard let statement = statementBalance else { return }
		let id = accountID
		result = await workspace.report { try await $0.reconciliation(id, statementBalance: statement) }
	}

	@discardableResult
	public func finish() async -> Bool {
		guard let statement = statementBalance else { return false }
		return await workspace.perform(.finishReconcile(accountId: accountID, statementBalance: statement))
	}

	public func addAdjustment() async {
		guard let statement = statementBalance else { return }
		if await workspace.perform(.addReconcileAdjustment(accountId: accountID, statementBalance: statement)) {
			await refresh()
		}
	}
}
