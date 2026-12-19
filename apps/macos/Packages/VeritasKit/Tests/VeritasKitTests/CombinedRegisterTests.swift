import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

@MainActor
struct CombinedRegisterTests {
	let session = AccountsFakeSession()

	private func workspace() async -> WorkspaceModel {
		let workspace = WorkspaceModel(library: AccountsFakeLibrary(session: session), format: MoneyFormat())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		return workspace
	}

	private func leg(_ id: String, account: String, amount: Int64) -> RegisterRow {
		var row = AccountsFakeSession.row(id, amount: amount)
		row.accountId = account
		row.accountName = account.capitalized
		return row
	}

	@Test func theThreeRegistersReadTheirOwnScopes() async {
		#expect(CombinedRegister.allCases.map(\.title) == ["All accounts", "On budget", "Off budget"])
		for kind in CombinedRegister.allCases {
			let register = RegisterModel(workspace: await workspace(), scope: kind.scope)
			await register.load()
			#expect(register.isCombined)
			#expect(register.accountID == nil)
			#expect(session.totalsAsked.last?.scope == kind.scope)
		}
	}

	@Test func aCombinedRegisterHasNoRunningBalance() async {
		session.rows = [leg("a", account: "checking", amount: -100)]
		let register = RegisterModel(workspace: await workspace(), scope: .all)
		await register.load()
		#expect(!register.showsBalance)
		await register.setSort(.date, ascending: true)
		#expect(!register.showsBalance)
		#expect(register.history == nil)
	}

	@Test func theHeaderFiguresAreTheCoresAndFollowTheFilter() async {
		session.totals = RegisterTotals(balance: -24_067_000, cleared: -24_043_500, uncleared: -23_500, filtered: nil)
		let register = RegisterModel(workspace: await workspace(), scope: .all)
		await register.load()
		#expect(register.totals?.balance == -24_067_000)
		#expect(register.totals?.filtered == nil)

		session.totals = RegisterTotals(balance: -24_067_000, cleared: -24_043_500, uncleared: -23_500, filtered: -2_500)
		await register.setFilter { $0.search = "coffee" }
		#expect(register.totals?.filtered == -2_500)
		#expect(session.totalsAsked.last?.filter.search == "coffee", "the core is asked with the register's own filter")
	}

	@Test func aNewTransactionStartsOnTheFirstOnBudgetAccountWhenNoneWasUsed() async {
		let editor = TransactionEditorModel(workspace: await workspace(), accountID: nil, reader: FakeAmounts.reader)
		await editor.load()
		#expect(editor.accountID == "checking")
		#expect(editor.accounts.map(\.id).contains("brokerage"), "any open account can be picked")
	}

	@Test func aNewTransactionStartsOnTheLastAccountUsed() async {
		let workspace = await workspace()
		let first = TransactionEditorModel(workspace: workspace, accountID: nil, reader: FakeAmounts.reader)
		await first.load()
		first.accountID = "visa"
		first.typeAmount("12.50")
		#expect(await first.save())
		guard case .addTransaction(let draft) = session.commands.last else { Issue.record("no add"); return }
		#expect(draft.accountId == "visa", "the picked account is written")
		#expect(workspace.lastUsedAccountID == "visa")

		let next = TransactionEditorModel(workspace: workspace, accountID: nil, reader: FakeAmounts.reader)
		await next.load()
		#expect(next.accountID == "visa")
	}

	@Test func aLastUsedAccountThatIsGoneFallsBackToTheFirstOnBudgetOne() async {
		let workspace = await workspace()
		workspace.noteUsed(account: "closed-card")
		let editor = TransactionEditorModel(workspace: workspace, accountID: nil, reader: FakeAmounts.reader)
		await editor.load()
		#expect(editor.accountID == "checking")
	}

	@Test func openingAnAccountMakesItTheDefaultForTheCombinedRegisters() async {
		let workspace = await workspace()
		workspace.go(to: .account(id: "savings"))
		workspace.go(to: .combined(.all))
		#expect(workspace.accountOnScreen == nil)
		let editor = TransactionEditorModel(workspace: workspace, accountID: workspace.accountOnScreen, reader: FakeAmounts.reader)
		await editor.load()
		#expect(editor.accountID == "savings")
	}

	@Test func editingARowKeepsItsOwnAccount() async {
		let row = leg("a", account: "brokerage", amount: -500)
		let editor = TransactionEditorModel(workspace: await workspace(), accountID: nil, editing: row, reader: FakeAmounts.reader)
		await editor.load()
		#expect(editor.accountID == "brokerage")
	}

	@Test func makeTransferIsOfferedForTwoLegsInDifferentAccounts() async {
		session.rows = [leg("out", account: "checking", amount: -7_000), leg("in", account: "brokerage", amount: 7_000)]
		session.transferAnswer = { ids in ids == ["in", "out"] }
		let register = RegisterModel(workspace: await workspace(), scope: .all)
		await register.load()
		register.selection = ["out", "in"]
		await register.refreshMakeTransfer()
		#expect(register.canMakeTransfer, "the core is asked with both ids, in a stable order")
		register.selection = ["out"]
		await register.refreshMakeTransfer()
		#expect(!register.canMakeTransfer, "one row is not a pair")
	}

	@Test func anAnswerForAnOlderSelectionIsDropped() async {
		let gate = Gate()
		session.transferAnswer = { _ in
			await gate.wait()
			return true
		}
		let register = RegisterModel(workspace: await workspace(), scope: .all)
		register.selection = ["out", "in"]
		let asking = Task { await register.refreshMakeTransfer() }
		await gate.waitUntilWaiting()
		register.selection = ["out"]
		await gate.open()
		await asking.value
		#expect(!register.canMakeTransfer, "the answer was for two rows, and one is selected")

		register.selection = ["out", "in"]
		let again = Task { await register.refreshMakeTransfer() }
		await gate.waitUntilWaiting()
		await gate.open()
		await again.value
		#expect(register.canMakeTransfer, "an answer for the current selection stands")
	}
}

/// Holds a fake read open until a test lets it finish.
private actor Gate {
	private var waiter: CheckedContinuation<Void, Never>?
	private var isOpen = false

	func wait() async {
		if isOpen { isOpen = false; return }
		await withCheckedContinuation { waiter = $0 }
	}

	func waitUntilWaiting() async {
		while waiter == nil, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
	}

	func open() {
		if let waiter {
			self.waiter = nil
			waiter.resume()
		} else {
			isOpen = true
		}
	}
}
