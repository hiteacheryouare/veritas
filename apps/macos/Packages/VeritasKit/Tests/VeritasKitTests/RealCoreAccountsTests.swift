import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// The Accounts screen's models against the real core on
/// fixtures/synthetic/all-features (R-ACC-1..5, R-XFER-1/3/4, R-DEBT-1/2).
@MainActor
struct RealCoreAccountsTests {
	static let checking = AllFeatures.checking
	static let savings = "66260e81-beca-4d3d-8ab4-00c8dc2c2ded"
	static let brokerage = "3128ef6e-0073-4914-b33a-9808cc093fa4"
	static let carLoan = "87979271-7007-41a8-a77e-7bce6f3e2da1"
	static let carLoanInterest = "78174a83-35a0-40b1-baa9-e64170eaada6"

	static func accounts(_ workspace: WorkspaceModel) async throws -> [String: AccountDetail] {
		let list = try #require(await workspace.report { try await $0.accounts() })
		return Dictionary(uniqueKeysWithValues: list.accounts.map { ($0.id, $0) })
	}

	static func checkingIsOffBudget(_ workspace: WorkspaceModel) async throws -> Bool? {
		try await accounts(workspace)[checking]?.offBudget
	}

	static func allRows(_ workspace: WorkspaceModel, _ scope: RegisterScope) async throws -> [RegisterRow] {
		let filter = RegisterFilter(search: nil, status: nil, from: nil, to: nil, categoryId: nil, payeeId: nil, uncategorized: false)
		return try #require(await workspace.report {
			try await $0.register(scope, filter: filter, sort: RegisterSort(key: .date, ascending: false), offset: 0, limit: 100_000)
		}).rows
	}

	@Test func theRegisterPagesThroughEveryRowAndItsTagsCountWhatsThere() async throws {
		// R-ACC-2, R-PERF-3: pages of 250, in the core's order.
		try await RealBudget.with { budget in
			let everything = try await Self.allRows(budget.workspace, .all)
			#expect(everything.count > RegisterModel.pageSize, "the fixture spans two pages")
			let register = RegisterModel(workspace: budget.workspace, scope: .all)
			await register.load()
			#expect(register.total == everything.count)
			#expect(register.loadedRows.count == RegisterModel.pageSize)
			#expect(register.row(at: RegisterModel.pageSize) == nil, "the next page isn't loaded until it's asked for")
			await eventually { register.loadedRows.count >= everything.count }
			#expect(register.loadedRows.map(\.id) == everything.map(\.id), "both pages, in order, with nothing twice")
			#expect(register.index(of: everything.last!.id) == everything.count - 1)

			let tags = try #require(await budget.workspace.report { try await $0.tags() })
			#expect(!tags.isEmpty)
			for tag in tags {
				let lines = everything.flatMap(\.lines).filter { ($0.notes ?? "").split(separator: " ").contains("#\(tag.name)") }.count
				let tagged = everything.filter { $0.tags.contains(tag.name) }.count + lines
				#expect(UInt64(tagged) == tag.count, "#\(tag.name): \(tag.count) counted, \(tagged) rows carry it")
			}
		}
	}

	@Test func theBalanceChartEndsOnTheRunningBalanceOfItsLastDay() async throws {
		// The register's chart over a date filter (R-ACC-2).
		try await RealBudget.with { budget in
			let register = RegisterModel(workspace: budget.workspace, scope: .account(accountId: Self.checking))
			await register.setFilter { $0.from = "2026-08-01"; $0.to = "2026-10-31" }
			let history = try #require(register.history)
			let points = history.points
			#expect(points.first?.date == "2026-08-01" && points.last?.date == "2026-10-31")
			let rows = try await Self.allRows(budget.workspace, .account(accountId: Self.checking))
			let closing = try #require(rows.first { $0.date <= "2026-10-31" }?.runningBalance)
			#expect(points.last?.balance == closing, "the chart's last day is the register's running balance that day")
			let opening = try #require(rows.first { $0.date <= "2026-08-01" }?.runningBalance)
			#expect(points.first?.balance == opening, "the chart opens on the end of the range's first day")
			let change = try #require(history.change)
			let tenths = (Double(closing - opening) * 1000 / Double(abs(opening))).rounded()
			#expect(change.tenths == Int64(tenths), "the change is (last − first) / |first| in tenths of a percent: \(change)")
		}
	}

	@Test func quickEntryRemembersThePayeeAndReconcileBalancesTheStatement() async throws {
		// R-ACC-4 (D38) and R-ACC-3.
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let editor = TransactionEditorModel(workspace: workspace, accountID: Self.checking)
			await editor.load()
			editor.typePayee("Corner")
			let grocer = try #require(editor.suggestions.first { $0.name == "Corner Grocer" })
			await editor.choose(grocer)
			let remembered = try #require(await workspace.report { try await $0.payeeMemory(grocer.id) })
			let memory = try #require(remembered)
			#expect(editor.remembered)
			#expect(editor.categoryID == memory.categoryId)
			#expect(editor.isDeposit == (memory.amount > 0))
			#expect(await editor.save())
			let rows = try await Self.allRows(workspace, .account(accountId: Self.checking))
			let saved = try #require(rows.first { $0.payeeName == "Corner Grocer" && $0.date == WorkspaceModel.today() })
			#expect(saved.amount == memory.amount, "the remembered amount, sign included")
			#expect(saved.categoryId == memory.categoryId)

			let account = try #require(try await Self.accounts(workspace)[Self.checking])
			let reconcile = ReconcileModel(workspace: workspace, accountID: Self.checking)
			let statement = account.cleared - 1_234
			await reconcile.check(statement)
			#expect(reconcile.result?.cleared == account.cleared)
			#expect(reconcile.result?.difference == -1_234)
			#expect(!reconcile.isBalanced)
			await reconcile.addAdjustment()
			#expect(reconcile.isBalanced, "the adjustment closes the gap")
			#expect(await reconcile.finish())
			let after = try await Self.allRows(workspace, .account(accountId: Self.checking))
			let unlocked = after.filter { $0.cleared && !$0.reconciled }
			#expect(unlocked.isEmpty, "finishing locks every cleared row")
			#expect(after.contains { $0.amount == -1_234 && $0.cleared && $0.reconciled })

			let register = RegisterModel(workspace: workspace, scope: .account(accountId: Self.checking))
			await register.load()
			let locked = try #require(after.first { $0.reconciled && !$0.isTransfer && $0.lines.isEmpty })
			let transfer = try #require(after.first { $0.reconciled && $0.isTransfer && $0.counterpartParentId == nil })
			let pair = try #require(transfer.counterpartId)
			let other = try await workspace.quietly { try await $0.registerRow(pair) }
			let open = try #require(after.first { !$0.reconciled && !$0.isTransfer && $0.lines.isEmpty })
			#expect(await register.delete([open.id])?.message == "Deleted the transaction")
			#expect(await register.delete([locked.id]) == AccountWords.deleted(1, with: nil, reconciled: [account.name]))
			let said = try #require(await register.delete([pair]))
			#expect(said.message.contains("matching row in \(account.name)") && said.message.contains("reconciled"), "the other side of \(other?.accountName ?? "") was locked")
		}
	}

	@Test func typingPlusAnAmountAfterATransactionsAmountAddsToIt() async throws {
		// PLAN §10: the budget cell's "+12.34" works the same in a transaction's amount field.
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let entry = TransactionEditorModel(workspace: workspace, accountID: Self.checking)
			await entry.load()
			entry.typePayee("Hardware Barn")
			entry.typeAmount("45.10+54.90")
			entry.categoryID = AllFeatures.groceries
			#expect(await entry.save(), "\(String(describing: entry.problem))")
			var rows = try await Self.allRows(workspace, .account(accountId: Self.checking))
			let saved = try #require(rows.first { $0.payeeName == "Hardware Barn" })
			#expect(saved.amount == -10_000)

			let edit = TransactionEditorModel(workspace: workspace, accountID: Self.checking, editing: saved)
			await edit.load()
			#expect(edit.amount.text == "100.00")
			edit.typeAmount("+")
			#expect(edit.amount.text == "100.00+", "typing + over the selected amount keeps it")
			edit.typeAmount("100.00+12.34")
			#expect(await edit.save(), "\(String(describing: edit.problem))")
			rows = try await Self.allRows(workspace, .account(accountId: Self.checking))
			let edited = try #require(rows.first { $0.id == saved.id })
			#expect(edited.amount == -11_234, "an expense of 112.34")
			#expect(edited.categoryId == AllFeatures.groceries)
		}
	}

	@Test func moveMoneyShowsBothBalancesBeforeAndAfterAndEditsThePairFromEitherSide() async throws {
		// R-XFER-1, R-XFER-3.
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let before = try await Self.accounts(workspace)
			let move = MoveMoneyModel(workspace: workspace, fromID: Self.checking)
			await move.load()
			move.toID = Self.savings
			move.typeAmount("100")
			await move.refreshPreview()
			let preview = try #require(move.preview)
			#expect(preview.question == nil, "between two budget accounts nothing is asked")
			#expect(move.showsAfter)
			#expect(preview.from.now == before[Self.checking]?.total && preview.to.now == before[Self.savings]?.total)
			#expect(preview.from.after == preview.from.now - 10_000 && preview.to.after == preview.to.now + 10_000)
			#expect(await move.save())
			var after = try await Self.accounts(workspace)
			#expect(after[Self.checking]?.total == preview.from.after)
			#expect(after[Self.savings]?.total == preview.to.after)

			let landed = try #require(try await Self.allRows(workspace, .account(accountId: Self.savings)).first { $0.transferAccountId == Self.checking && $0.amount == 10_000 })
			let count = try await Self.allRows(workspace, .all).count
			let edit = MoveMoneyModel(workspace: workspace, fromID: Self.savings, editing: landed)
			await edit.load()
			#expect(edit.fromID == Self.checking && edit.toID == Self.savings, "opened from the side it arrived on, it still moves money out of Checking")
			edit.typeAmount("125")
			await edit.refreshPreview()
			#expect(!edit.showsAfter, "the balances already count the saved move, so After would take it off twice")
			#expect(await edit.save())
			after = try await Self.accounts(workspace)
			#expect(after[Self.checking]?.total == (before[Self.checking]?.total ?? 0) - 12_500)
			#expect(after[Self.savings]?.total == (before[Self.savings]?.total ?? 0) + 12_500)
			let rows = try await Self.allRows(workspace, .all)
			#expect(rows.count == count, "the edit keeps the pair, it doesn't add one")
			let edited = try #require(rows.first { $0.id == landed.id })
			#expect(edited.amount == 12_500)
			#expect(rows.first { $0.id == edited.counterpartId }?.amount == -12_500)
		}
	}

	/// Behind the dialog's own guard: the core refuses the same new move or loan payment a second time.
	@Test func theCoreRefusesTheSameMoveTwice() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let payee = try #require(await workspace.report { try await $0.payees() }?.first { $0.transferAccountId == Self.savings })
			let move = Command.addTransaction(transaction: TransactionDraft(
				id: "move-once", accountId: Self.checking, date: WorkspaceModel.today(), amount: -10_000, payeeId: payee.id, payeeName: nil,
				categoryId: nil, notes: nil, cleared: false, splits: []
			))
			#expect(await workspace.perform(move))
			let count = try await Self.allRows(workspace, .all).count
			var refusal: String?
			#expect(await !workspace.perform(move, inline: { refusal = $0 }))
			#expect(refusal != nil)
			#expect(try await Self.allRows(workspace, .all).count == count)
		}
	}

	@Test func moneyLeavingTheBudgetAsksWhatItIsAndMakesASavingsEnvelopeInAHiddenGroupOnlyWhenTold() async throws {
		// R-XFER-4, CLS-4.1: no envelope has the savings kind, so one is made,
		// and its group is hidden, so it's shown again only with the person's yes.
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let month = try #require(Month(date: WorkspaceModel.today()))
			#expect(await workspace.perform(.createCategoryGroup(name: "Savings")))
			let group = try #require(await workspace.budgetMonth(month)?.groups.first { $0.name == "Savings" })
			#expect(await workspace.perform(.setCategoryGroupHidden(groupId: group.id, hidden: true)))
			let plan = try #require(await workspace.report { try await $0.kindCategoryPlan(.savings) })
			#expect(plan.groupName == "Savings" && plan.groupIsHidden, "the hidden Savings group is reused")

			let move = MoveMoneyModel(workspace: workspace, fromID: Self.checking)
			await move.load()
			move.toID = Self.brokerage
			move.typeAmount("250")
			await move.refreshPreview()
			#expect(move.asksPurpose, "money leaving the budget asks what it is")
			#expect(!move.canSave, "and can't be saved until it's answered")
			move.purpose.answer = .saving
			#expect(move.purpose.needsKind, "no envelope is for savings yet")
			await move.purpose.chooseNewEnvelope()
			#expect(move.purpose.newEnvelopeName == "Savings")
			let prompt = try #require(move.purpose.unhidePrompt)
			#expect(prompt.contains(plan.groupName))
			#expect(move.canSave)
			#expect(await move.save(), "saved after the person confirms")

			let target = try #require(await workspace.report { try await $0.kindTarget(.savings) })
			guard case .one(let envelope) = target else {
				Issue.record("the new envelope is the savings envelope, got \(target)")
				return
			}
			let sheet = try #require(await workspace.budgetMonth(month))
			let shown = try #require(sheet.groups.first { $0.id == group.id })
			#expect(!shown.hidden, "the group shows again")
			#expect(shown.envelopes.contains { $0.id == envelope && $0.name == "Savings" })
			let leg = try #require(try await Self.allRows(workspace, .account(accountId: Self.checking)).first { $0.transferAccountId == Self.brokerage && $0.amount == -25_000 })
			#expect(leg.categoryId == envelope, "the on-budget side is filed under it (CLS-1)")
		}
	}

	@Test func aHiddenSavingsEnvelopeIsShownAgainInsteadOfMakingASecond() async throws {
		// CLS-4.1: the only savings envelope is hidden, so the answer revives it.
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let month = try #require(Month(date: WorkspaceModel.today()))
			let first = MoveMoneyModel(workspace: workspace, fromID: Self.checking)
			await first.load()
			first.toID = Self.brokerage
			first.typeAmount("100")
			await first.refreshPreview()
			first.purpose.answer = .saving
			await first.purpose.chooseNewEnvelope()
			#expect(await first.save())
			guard case .one(let envelope) = try #require(await workspace.report({ try await $0.kindTarget(.savings) })) else {
				Issue.record("the first move made the savings envelope")
				return
			}
			#expect(await workspace.perform(.setCategoryHidden(categoryId: envelope, hidden: true)))

			let move = MoveMoneyModel(workspace: workspace, fromID: Self.checking)
			await move.load()
			move.toID = Self.brokerage
			move.typeAmount("250")
			await move.refreshPreview()
			move.purpose.answer = .saving
			#expect(move.purpose.revival?.categoryId == envelope, "the hidden envelope is offered")
			#expect(!move.purpose.canCreateEnvelope)
			#expect(move.purpose.confirmation?.title == "Show \"Savings\" again and use it?")
			#expect(await move.save(), "saved after the person confirms")

			let target = try #require(await workspace.report { try await $0.kindTarget(.savings) })
			#expect(target == .one(categoryId: envelope), "still one savings envelope, shown again")
			let sheet = try #require(await workspace.budgetMonth(month))
			#expect(sheet.groups.flatMap(\.envelopes).contains { $0.id == envelope && !$0.hidden })
			let leg = try #require(try await Self.allRows(workspace, .account(accountId: Self.checking)).first { $0.transferAccountId == Self.brokerage && $0.amount == -25_000 })
			#expect(leg.categoryId == envelope)
		}
	}

	@Test func aRefusedSaveLeavesTheEnvelopeHiddenAndOneUndoTakesBackBoth() async throws {
		// CLS-4.1 through v13's saveTransactionWithEnvelope: the revive and the transaction are one step.
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let month = try #require(Month(date: WorkspaceModel.today()))
			let first = MoveMoneyModel(workspace: workspace, fromID: Self.checking)
			await first.load()
			first.toID = Self.brokerage
			first.typeAmount("100")
			await first.refreshPreview()
			first.purpose.answer = .saving
			await first.purpose.chooseNewEnvelope()
			#expect(await first.save())
			guard case .one(let envelope) = try #require(await workspace.report({ try await $0.kindTarget(.savings) })) else {
				Issue.record("the first move made the savings envelope")
				return
			}
			#expect(await workspace.perform(.setCategoryHidden(categoryId: envelope, hidden: true)))
			let rowsBefore = try await Self.allRows(workspace, .account(accountId: Self.checking)).count
			func isHidden() async throws -> Bool {
				let sheet = try #require(await workspace.budgetMonth(month))
				return try #require(sheet.groups.flatMap(\.envelopes).first { $0.id == envelope }).hidden
			}

			let move = MoveMoneyModel(workspace: workspace, fromID: Self.checking)
			await move.load()
			move.toID = Self.brokerage
			move.typeAmount("250")
			await move.refreshPreview()
			move.purpose.answer = .saving
			try #require(move.purpose.revival?.categoryId == envelope)
			let payee = try #require(await workspace.report { try await $0.payees() }?.first { $0.transferAccountId == Self.brokerage }).id
			let refused = TransactionDraft(
				id: UUID().uuidString.lowercased(), accountId: Self.checking, date: "2026-02-30", amount: -25_000, payeeId: payee, payeeName: nil,
				categoryId: nil, notes: nil, cleared: false, splits: []
			)
			#expect(!(await workspace.perform(move.purpose.command(saving: refused, editing: nil))), "the core refuses a date that doesn't exist")
			#expect(try await isHidden(), "the refused save left the envelope hidden")
			#expect(try await Self.allRows(workspace, .account(accountId: Self.checking)).count == rowsBefore, "and wrote no transaction")
			#expect(try await workspace.report { try await $0.kindTarget(.savings) } == .oneHidden(category: try #require(move.purpose.revival)))

			#expect(await move.save())
			#expect(try await !isHidden())
			#expect(try await Self.allRows(workspace, .account(accountId: Self.checking)).count == rowsBefore + 1)
			await workspace.undo()
			#expect(try await isHidden(), "one undo hides it again")
			#expect(try await Self.allRows(workspace, .account(accountId: Self.checking)).count == rowsBefore, "and removes the transaction with it")
		}
	}

	@Test func aLoanPaymentSplitsIntoPrincipalInterestEscrowAndFeesAndDeletingTheLoanSideNamesEveryLine() async throws {
		// R-DEBT-1, R-DEBT-2, DEBT-6 A.5.
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let accounts = AccountsModel(workspace: workspace)
			await accounts.load()
			let editor = accounts.loanTermsEditor(accounts.loans[Self.carLoan])
			editor.rateText = "6.5%"
			editor.paymentDay = 5
			editor.lender = "Auto Lender"
			#expect(await editor.save(to: Self.carLoan))
			let stored = try #require(await workspace.report { try await $0.loanTerms(Self.carLoan) })
			let terms = try #require(stored)
			#expect(terms.rateE8 == 6_500_000 && terms.paymentDay == 5 && terms.lender == "Auto Lender")

			let debt = try #require(await workspace.report { try await $0.kindCategoryPlan(.debtPrincipal) })
			_ = debt
			let principal = try #require(await workspace.report { try await $0.createKindCategory(kind: .debtPrincipal, name: "Car principal", unhideGroup: false) })
			let before = try await Self.accounts(workspace)
			let move = MoveMoneyModel(workspace: workspace, fromID: Self.carLoan)
			await move.load()
			#expect(move.toID == Self.carLoan, "Move money opened on a loan pays it")
			#expect(move.fromID == Self.checking)
			move.typeAmount("380")
			move.interest.type("62.50")
			move.showsEscrowAndFees = true
			move.escrow.type("40")
			move.fees.type("5")
			move.principalCategoryID = principal
			move.interestCategoryID = Self.carLoanInterest
			move.escrowCategoryID = AllFeatures.household
			move.feesCategoryID = AllFeatures.household
			await move.refreshPreview()
			#expect(move.isLoanPayment)
			let preview = try #require(move.loan)
			#expect(preview.principal == 38_000 - 6_250 - 4_000 - 500, "principal is what's left of the payment")
			#expect(await move.save())

			let after = try await Self.accounts(workspace)
			#expect(after[Self.checking]?.total == (before[Self.checking]?.total ?? 0) - 38_000)
			#expect(after[Self.carLoan]?.total == (before[Self.carLoan]?.total ?? 0) + preview.principal, "only principal reduces the loan")
			let payment = try #require(try await Self.allRows(workspace, .account(accountId: Self.checking)).first { $0.amount == -38_000 && !$0.lines.isEmpty })
			#expect(payment.lines.map(\.amount).reduce(0, +) == -38_000)
			#expect(Set(payment.lines.compactMap(\.categoryId)) == [principal, Self.carLoanInterest, AllFeatures.household])
			#expect(payment.lines.count == 4, "principal, interest, escrow and fees")

			let register = RegisterModel(workspace: workspace, scope: .account(accountId: Self.carLoan))
			await register.load()
			let loanSide = try #require(register.loadedRows.first { $0.counterpartParentId == payment.id })
			let steps = workspace.stepCount
			async let first = register.delete([loanSide.id])
			async let second = register.delete([loanSide.id])
			let checking = try #require(before[Self.checking]?.name)
			#expect(await [first, second].compactMap(\.self) == [AccountWords.deleted(1, with: .split(accountName: checking))], "a double press deletes it once, and says the whole split went")
			#expect(workspace.stepCount == steps + 1)
			#expect(try await !Self.allRows(workspace, .account(accountId: Self.checking)).contains { $0.id == payment.id }, "the payment it came from goes too")

			await workspace.undo()
			#expect(try await Self.allRows(workspace, .account(accountId: Self.checking)).first { $0.id == payment.id } == payment, "one undo brings back every line")
			#expect(try await Self.allRows(workspace, .account(accountId: Self.carLoan)).contains { $0.id == loanSide.id })

			let loan = try #require(before[Self.carLoan]?.name)
			#expect(await register.delete([payment.id]) == AccountWords.deleted(1, with: .rows(accountName: loan, rows: 1)), "from checking, the payment is the row that was chosen")
		}
	}

	/// The next payment starts with the envelopes of the last one, except any put away since. Save is off until each part has one.
	@Test func aPaymentNeverStartsInAnEnvelopePutAwayAndEveryPartNeedsOne() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let principal = try #require(await workspace.report { try await $0.createKindCategory(kind: .debtPrincipal, name: "Car principal", unhideGroup: false) })
			let last = MoveMoneyModel(workspace: workspace, fromID: Self.carLoan)
			await last.load()
			last.typeAmount("380")
			last.interest.type("62.50")
			await last.refreshPreview()
			#expect(last.principalCategoryID == principal, "the only debt paydown envelope there is")
			last.interestCategoryID = Self.carLoanInterest
			#expect(last.canSave)
			last.escrow.type("40")
			await last.refreshPreview()
			#expect(!last.canSave, "the escrow has no envelope")
			last.escrowCategoryID = AllFeatures.household
			#expect(last.canSave)
			last.fees.type("5")
			await last.refreshPreview()
			#expect(!last.canSave, "the fees have no envelope")
			last.feesCategoryID = AllFeatures.household
			#expect(last.canSave)
			try #require(await last.save(), "\(last.problem ?? "")")

			for envelope in [principal, Self.carLoanInterest] {
				#expect(await workspace.perform(.setCategoryHidden(categoryId: envelope, hidden: true)))
			}
			_ = try #require(await workspace.report { try await $0.createKindCategory(kind: .debtPrincipal, name: "Another loan", unhideGroup: false) })
			let next = MoveMoneyModel(workspace: workspace, fromID: Self.carLoan)
			await next.load()
			await next.refreshPreview()
			next.interest.type("62.50")
			await next.refreshPreview()
			#expect(next.escrowCategoryID == AllFeatures.household)
			#expect(next.principalCategoryID == nil && next.interestCategoryID == nil, "no other envelope takes their place")
			#expect(!next.canSave)
		}
	}

	/// A payment to a loan that isn't divided is one transfer, and editing it from either side keeps its envelope.
	@Test(arguments: ["principal", AllFeatures.household, nil] as [String?], [true, false]) func editingATransferToALoanKeepsItsEnvelope(_ filed: String?, fromTheLoan: Bool) async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let principal = try #require(await workspace.report { try await $0.createKindCategory(kind: .debtPrincipal, name: "Car principal", unhideGroup: false) })
			let envelope = filed == "principal" ? principal : filed
			let payee = try #require(await workspace.report { try await $0.payees() }?.first { $0.transferAccountId == Self.carLoan })
			#expect(await workspace.perform(.addTransaction(transaction: TransactionDraft(
				id: "whole-payment", accountId: Self.checking, date: WorkspaceModel.today(), amount: -31_111, payeeId: payee.id, payeeName: nil,
				categoryId: envelope, notes: nil, cleared: false, splits: []
			))))
			let paid = try #require(try await Self.allRows(workspace, .account(accountId: Self.checking)).first { $0.id == "whole-payment" })
			#expect(paid.categoryId == envelope)
			let landed = try #require(try await Self.allRows(workspace, .account(accountId: Self.carLoan)).first { $0.id == paid.counterpartId })

			let edit = MoveMoneyModel(workspace: workspace, fromID: fromTheLoan ? Self.carLoan : Self.checking, editing: fromTheLoan ? landed : paid)
			await edit.load()
			await edit.refreshPreview()
			#expect(edit.isLoanPayment && edit.asksPurpose, "the sheet shows the envelope it's in")
			#expect(edit.purpose.categoryID == envelope && (edit.purpose.answer == nil) == (envelope == nil), "it opens on what it has, and suggests nothing for one with none")
			edit.notes = "Paid at the branch"
			#expect(await edit.save())
			let saved = try #require(try await Self.allRows(workspace, .account(accountId: Self.checking)).first { $0.id == "whole-payment" })
			#expect(saved.notes == "Paid at the branch" && saved.amount == -31_111)
			#expect(saved.categoryId == envelope, "a note never files it")
		}
	}

	/// A move across the budget's edge with no envelope, and its other side.
	private static func recordUnfiled(_ workspace: WorkspaceModel, with outside: String, amount: Int64) async throws -> (budget: RegisterRow, outside: RegisterRow) {
		let payee = try #require(await workspace.report { try await $0.payees() }?.first { $0.transferAccountId == outside })
		#expect(await workspace.perform(.addTransaction(transaction: TransactionDraft(
			id: "unfiled", accountId: checking, date: WorkspaceModel.today(), amount: amount, payeeId: payee.id, payeeName: nil,
			categoryId: nil, notes: nil, cleared: false, splits: []
		))))
		let row = try #require(try await allRows(workspace, .account(accountId: checking)).first { $0.id == "unfiled" })
		#expect(row.categoryId == nil)
		return (row, try #require(try await allRows(workspace, .account(accountId: outside)).first { $0.id == row.counterpartId }))
	}

	/// However many envelopes could take it, changing the note, the date or the amount files nothing.
	@Test(arguments: [(true, -31_111), (true, 31_111), (false, -31_111), (false, 31_111)] as [(Bool, Int64)], [true, false])
	func aMoveWithNoEnvelopeKeepsNoneUntilTheyAnswer(_ move: (isLoan: Bool, amount: Int64), fromOutside: Bool) async throws {
		let outside = move.isLoan ? Self.carLoan : Self.brokerage
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let sides = try await Self.recordUnfiled(workspace, with: outside, amount: move.amount)
			let month = try #require(Month(date: WorkspaceModel.today()))
			let budgeted = try #require(await workspace.budgetMonth(month)).budgeted
			let session = try #require(workspace.session)
			let made = [(AllFeatures.household, AllFeatures.gifts), (AllFeatures.groceries, AllFeatures.vacation)]
			for envelopes in 0 ... made.count {
				if envelopes > 0 {
					try await session.setCategoryKind(made[envelopes - 1].0, kind: .debtPrincipal)
					try await session.setCategoryKind(made[envelopes - 1].1, kind: .savings)
				}
				let editing = try #require(await workspace.report { try await $0.registerRow(fromOutside ? sides.outside.id : sides.budget.id) })
				let edit = MoveMoneyModel(workspace: workspace, fromID: fromOutside ? outside : Self.checking, editing: editing)
				await edit.load()
				#expect(edit.asksPurpose && edit.purpose.answer == nil && edit.purpose.categoryID == nil, "the question is open")
				#expect(edit.canSave, "\(envelopes) more envelopes of each kind")
				edit.notes = "Note \(envelopes)"
				let day = try #require(Calendar.current.date(byAdding: .day, value: -1, to: edit.date))
				edit.date = day
				edit.typeAmount("\(312 + envelopes)")
				await edit.refreshPreview()
				#expect(await edit.save())
				let saved = try #require(await workspace.report { try await $0.registerRow(sides.budget.id) })
				#expect(saved.categoryId == nil && saved.notes == "Note \(envelopes)" && abs(saved.amount) == Int64(31_200 + envelopes * 100))
				#expect(saved.counterpartId == sides.outside.id && saved.date == TransactionEditorModel.civilDate(day))
			}
			#expect(try #require(await workspace.budgetMonth(month)).budgeted == budgeted)

			let edit = MoveMoneyModel(workspace: workspace, fromID: Self.checking, editing: sides.budget)
			await edit.load()
			edit.purpose.answer = .debt
			#expect(!edit.canSave, "once answered, it needs one of the two envelopes")
			let chosen = try #require(edit.purpose.choices.first).id
			await edit.purpose.choose(chosen)
			#expect(await edit.save())
			#expect(await workspace.report { try await $0.registerRow(sides.budget.id) }?.categoryId == chosen)
		}
	}

	@Test func aMoveWithNoEnvelopeIsAskedAboutWhenItGoesSomewhereElse() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let principal = try #require(await workspace.report { try await $0.createKindCategory(kind: .debtPrincipal, name: "Car principal", unhideGroup: false) })
			let sides = try await Self.recordUnfiled(workspace, with: Self.brokerage, amount: -31_111)
			let edit = MoveMoneyModel(workspace: workspace, fromID: Self.checking, editing: sides.budget)
			await edit.load()
			edit.toID = Self.carLoan
			#expect(!edit.canSave)
			await edit.refreshPreview()
			#expect(edit.purpose.answer == .debt && edit.purpose.categoryID == principal, "a loan suggests its envelope, as a new move does")

			edit.toID = Self.brokerage
			await edit.refreshPreview()
			#expect(edit.purpose.answer == nil && edit.canSave, "back where it was, it's left alone again")

			edit.toID = Self.carLoan
			await edit.refreshPreview()
			#expect(await edit.save())
			let saved = try #require(await workspace.report { try await $0.registerRow(sides.budget.id) })
			#expect(saved.categoryId == principal && saved.transferAccountId == Self.carLoan)
		}
		try await RealBudget.with { budget in
			let sides = try await Self.recordUnfiled(budget.workspace, with: Self.carLoan, amount: -31_111)
			let edit = MoveMoneyModel(workspace: budget.workspace, fromID: Self.checking, editing: sides.budget)
			await edit.load()
			edit.toID = Self.brokerage
			await edit.refreshPreview()
			#expect(edit.asksPurpose && edit.purpose.answer == nil && !edit.canSave, "somewhere new needs an answer")
		}
	}

	/// The sheet loads and asks at the same time, and the envelope is on the budget's side whichever register it opened from.
	@Test(arguments: [true, false]) func editingBorrowedMoneyOpensOnItsEnvelope(_ fromTheLoan: Bool) async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			_ = try #require(await workspace.report { try await $0.createKindCategory(kind: .debtPrincipal, name: "Car principal", unhideGroup: false) })
			let payee = try #require(await workspace.report { try await $0.payees() }?.first { $0.transferAccountId == Self.carLoan })
			#expect(await workspace.perform(.addTransaction(transaction: TransactionDraft(
				id: "borrowed", accountId: Self.checking, date: WorkspaceModel.today(), amount: 52_345, payeeId: payee.id, payeeName: nil,
				categoryId: AllFeatures.household, notes: nil, cleared: false, splits: []
			))))
			let deposit = try #require(try await Self.allRows(workspace, .account(accountId: Self.checking)).first { $0.id == "borrowed" })
			let lent = try #require(try await Self.allRows(workspace, .account(accountId: Self.carLoan)).first { $0.id == deposit.counterpartId })

			let edit = MoveMoneyModel(workspace: workspace, fromID: fromTheLoan ? Self.carLoan : Self.checking, editing: fromTheLoan ? lent : deposit)
			await edit.refreshPreview()
			#expect(edit.preview == nil && edit.purpose.question == nil && !edit.canSave, "nothing is asked until the other side is here")
			async let loading: Void = edit.load()
			async let asking: Void = edit.refreshPreview()
			_ = await (loading, asking)
			#expect(edit.asksPurpose && edit.purpose.answer == .other)
			#expect(edit.purpose.categoryID == AllFeatures.household, "it opens on the envelope it has")
			#expect(edit.canSave)
			edit.notes = "Lender's check"
			#expect(await edit.save())
			let saved = try #require(try await Self.allRows(workspace, .account(accountId: Self.checking)).first { $0.id == "borrowed" })
			#expect(saved.notes == "Lender's check" && saved.amount == 52_345 && saved.categoryId == AllFeatures.household)
			#expect(saved.counterpartId == lent.id)
		}
	}

	/// The core knows the answer once it's given, and saving still sends it (LN-5.8).
	@Test func aLoanPaymentKeepsTheTransactionItWasSaidToBe() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let principal = try #require(await workspace.report { try await $0.createKindCategory(kind: .debtPrincipal, name: "Car principal", unhideGroup: false) })
			for id in ["lender-a", "lender-b"] {
				#expect(await workspace.perform(.addTransaction(transaction: TransactionDraft(
					id: id, accountId: Self.carLoan, date: WorkspaceModel.today(), amount: 31_750, payeeId: nil, payeeName: "Payment received",
					categoryId: nil, notes: nil, cleared: false, splits: []
				))))
			}
			let move = MoveMoneyModel(workspace: workspace, fromID: Self.carLoan)
			await move.load()
			move.typeAmount("380")
			move.interest.type("62.50")
			move.principalCategoryID = principal
			move.interestCategoryID = Self.carLoanInterest
			await move.refreshPreview()
			let question = try #require(move.loan?.asks)
			#expect(Set(question.choices.map(\.id)) == ["lender-a", "lender-b"] && !move.canSave)
			move.loanSides[question] = .existing("lender-b")
			await move.refreshPreview()
			await move.refreshPreview()
			let again = try #require(move.loan?.asks, "the answer can still be changed")
			#expect(move.loanSides[again] == .existing("lender-b") && move.canSave)
			#expect(await move.save(), "the first press saves it")

			let rows = try await Self.allRows(workspace, .account(accountId: Self.carLoan))
			#expect(rows.first { $0.id == "lender-b" }?.transferAccountId == Self.checking)
			#expect(rows.first { $0.id == "lender-a" }?.transferAccountId == nil)
			#expect(rows.filter { $0.amount == 31_750 }.count == 2, "it joins one, and adds none")
		}
	}

	@Test func aLoanPaymentLeavesThePrincipalEnvelopesBudgetAlone() async throws {
		// DEBT-6 A.6: funding the principal waits for the core's
		// LoanPaymentDraft.fundPrincipal (#72), so the sheet doesn't offer it
		// and a payment changes no budget, even when the amount changes after
		// the last preview.
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let principal = try #require(await workspace.report { try await $0.createKindCategory(kind: .debtPrincipal, name: "Car principal", unhideGroup: false) })
			let month = try #require(Month(date: WorkspaceModel.today()))
			let before = try #require(await workspace.budgetMonth(month)).row(principal).budgeted
			let move = MoveMoneyModel(workspace: workspace, fromID: Self.carLoan)
			await move.load()
			move.typeAmount("380")
			move.interest.type("62.50")
			move.principalCategoryID = principal
			move.interestCategoryID = Self.carLoanInterest
			await move.refreshPreview()
			#expect(move.loan?.principal == 31_750)
			move.typeAmount("400")
			#expect(await move.save())
			let payment = try #require(try await Self.allRows(workspace, .account(accountId: Self.checking)).first { $0.amount == -40_000 && !$0.lines.isEmpty })
			let paid = try #require(payment.lines.first { $0.categoryId == principal }).amount
			#expect(paid == -33_750)
			let after = try #require(await workspace.budgetMonth(month)).row(principal).budgeted
			#expect(after == before, "Veritas budgets nothing for the principal until the core does it in the same command")
		}
	}

	@Test func aPaymentShortOfItsPartsIsShortByInterestEscrowAndFeesLessTheTotal() async throws {
		// DEBT-2.2: $50 against $30 interest and $40 escrow is $20 short, and can't be saved.
		try await RealBudget.with { budget in
			let move = MoveMoneyModel(workspace: budget.workspace, fromID: Self.carLoan)
			await move.load()
			move.typeAmount("50")
			move.interest.type("30")
			move.escrow.type("40")
			await move.refreshPreview()
			#expect(move.loan?.problem == .paymentTooSmall(shortBy: 2_000))
			#expect(!move.canSave)
		}
	}

	@Test func aPaymentWithNoInterestSavesWithoutAnInterestCategory() async throws {
		// A 0 interest writes no interest line, so it needs no category.
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let principal = try #require(await workspace.report { try await $0.createKindCategory(kind: .debtPrincipal, name: "Car principal", unhideGroup: false) })
			let move = MoveMoneyModel(workspace: workspace, fromID: Self.carLoan)
			await move.load()
			move.typeAmount("250")
			move.interest.type("0")
			move.principalCategoryID = principal
			move.interestCategoryID = nil
			await move.refreshPreview()
			#expect(move.canSave)
			#expect(await move.save())
			let payment = try #require(try await Self.allRows(workspace, .account(accountId: Self.checking)).first { $0.amount == -25_000 })
			#expect(payment.lines.isEmpty ? payment.categoryId == principal : payment.lines.allSatisfy { $0.categoryId == principal })
		}
	}

	@Test func blankInterestAndEscrowSaveAsAPrincipalOnlyPayment() async throws {
		// DEBT-3 can leave interest blank. A blank part is 0, not a refused field.
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let principal = try #require(await workspace.report { try await $0.createKindCategory(kind: .debtPrincipal, name: "Car principal", unhideGroup: false) })
			let move = MoveMoneyModel(workspace: workspace, fromID: Self.carLoan)
			await move.load()
			move.typeAmount("275")
			move.interest.type("")
			move.escrow.type("")
			move.principalCategoryID = principal
			await move.refreshPreview()
			#expect(move.loan?.principal == 27_500)
			#expect(await move.save(), "\(String(describing: move.problem))")
			let payment = try #require(try await Self.allRows(workspace, .account(accountId: Self.checking)).first { $0.amount == -27_500 })
			let categories = payment.lines.isEmpty ? [payment.categoryId] : payment.lines.map(\.categoryId)
			#expect(categories == [principal], "principal only: no interest or escrow line")
		}
	}

	@Test func payeesRenameMergeAndFavoriteAndTheRegisterFollows() async throws {
		// R-ACC-5.
		try await RealBudget.with { budget in
			let model = PayeesModel(workspace: budget.workspace)
			await model.load()
			let cafe = try #require(model.payees.first { $0.name == "Bean There Cafe" })
			let trattoria = try #require(model.payees.first { $0.name == "Trattoria" })
			let transfer = try #require(model.payees.first { $0.transferAccountId == Self.savings })
			let rows = try await Self.allRows(budget.workspace, .all)
			let both = rows.filter { $0.payeeId == cafe.id || $0.payeeId == trattoria.id }.count

			#expect(await model.rename(cafe.id, to: "Bean There"))
			model.selection = [cafe.id, trattoria.id, transfer.id]
			#expect(Set(model.mergeable.map(\.id)) == [cafe.id, trattoria.id], "an account's transfer payee isn't merged")
			await model.merge(into: cafe.id)
			await model.setFavorite(cafe.id, true)
			let merged = try #require(model.payees.first { $0.id == cafe.id })
			#expect(merged.name == "Bean There" && merged.favorite)
			#expect(merged.transactions == UInt64(both), "Trattoria's rows now count under it")
			#expect(!model.payees.contains { $0.id == trattoria.id })
			#expect(model.payees.contains { $0.id == transfer.id })
			let after = try await Self.allRows(budget.workspace, .all)
			#expect(after.filter { $0.payeeName == "Bean There" }.count == both, "the register reads every merged row under the new name")
			#expect(after.count == rows.count, "merging keeps every row")
		}
	}

	@Test func afterAPaymentWithNoInterestTheNextPaymentPrefillsNoInterest() async throws {
		// DEBT-3: the next payment starts from the last one's figures. The last
		// one had no interest, $40 escrow and $5 fees, so it pre-fills 0 interest
		// and $40 escrow, never escrow's figure as interest.
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let principal = try #require(await workspace.report { try await $0.createKindCategory(kind: .debtPrincipal, name: "Car principal", unhideGroup: false) })
			let move = MoveMoneyModel(workspace: workspace, fromID: Self.carLoan)
			await move.load()
			move.typeAmount("300")
			move.interest.type("0")
			move.showsEscrowAndFees = true
			move.escrow.type("40")
			move.fees.type("5")
			move.principalCategoryID = principal
			move.interestCategoryID = nil
			move.escrowCategoryID = AllFeatures.household
			move.feesCategoryID = AllFeatures.funMoney
			await move.refreshPreview()
			#expect(await move.save())
			#expect(try await budget.sqlite("SELECT count(*) FROM transactions WHERE category = ''") == [["0"]], "the empty interest category v10 is sent is never written")
			let defaults = try #require(await workspace.report { try await $0.loanPaymentDefaults(Self.carLoan, today: WorkspaceModel.today()) })
			// v13 (L-5c): parts come from the recorded lines, never by position, and no interest line pre-fills none.
			#expect(defaults.total == 29_500, "the last payment less its fees: \(String(describing: defaults.total))")
			#expect(defaults.interest == nil, "interest: \(String(describing: defaults.interest))")
			#expect(defaults.escrow == 4_000, "escrow: \(String(describing: defaults.escrow))")
			#expect(defaults.interestCategoryId != AllFeatures.household, "escrow's envelope isn't the interest envelope")
		}
	}

	@Test func movingCheckingOffBudgetAsksFirstWritesOnConfirmAndOneUndoTakesItBack() async throws {
		// ST-11.6 against the real core: the preview writes nothing, the
		// confirm writes the flag, and undo restores it.
		try await RealBudget.with { budget in
			let model = AccountsModel(workspace: budget.workspace)
			await model.load()
			await model.requestFlip(Self.checking)
			let confirm = try #require(model.flipConfirm, "checking has history that would be reclassified")
			#expect(confirm.action == "Move Off Budget")
			#expect(confirm.summary != nil)
			let before = try await Self.checkingIsOffBudget(budget.workspace)
			#expect(before == false, "nothing written yet")

			await model.confirmFlip()
			let afterConfirm = try await Self.checkingIsOffBudget(budget.workspace)
			#expect(afterConfirm == true)
			#expect(model.offBudget.contains { $0.id == Self.checking })

			await budget.workspace.undo()
			let afterUndo = try await Self.checkingIsOffBudget(budget.workspace)
			#expect(afterUndo == false)
		}
	}

	@Test func cancellingTheConfirmWritesNothingInTheRealCore() async throws {
		try await RealBudget.with { budget in
			let model = AccountsModel(workspace: budget.workspace)
			await model.load()
			await model.requestFlip(Self.checking)
			#expect(model.flipConfirm != nil)
			model.cancelFlip()
			let afterCancel = try await Self.checkingIsOffBudget(budget.workspace)
			#expect(afterCancel == false)
		}
	}

	@Test func aReadOnlyBudgetOffersNoWrites() async throws {
		try await RealBudget.with { budget in
			let directory = try budget.directory
			let document = try budget.document
			await budget.workspace.closeBudget()
			try ActualDatabase.executeNative(directory, "UPDATE budget SET budget_type = 'tracking'")
			await budget.workspace.reopen(document: document)
			let register = RegisterModel(workspace: budget.workspace, scope: .account(accountId: Self.checking))
			await register.load()
			#expect(register.isReadOnly)
			let move = MoveMoneyModel(workspace: budget.workspace, fromID: Self.checking)
			await move.load()
			move.toID = Self.savings
			move.typeAmount("10")
			#expect(!move.canSave)
			#expect(!(await move.save()))
			#expect(AccountsModel(workspace: budget.workspace).isReadOnly)
		}
	}
}
