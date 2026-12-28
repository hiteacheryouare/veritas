import AppKit
import SwiftUI
import Testing
import VeritasCore
@testable import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// The dialogs people use most, through the real takeover and the real core
/// (fixtures/synthetic/all-features): Esc closes without writing anything,
/// Return runs the default action and the result reaches the budget, a
/// destructive confirm holds until it is answered, and the undo toast takes
/// back exactly the change it names, the same way ⌘Z does.
@MainActor
@Suite(.serialized)
struct TakeoverJourneyTests {
	static let checking = "0a1c000f-c328-42b8-8966-a4be59a2504b"
	static let savings = "66260e81-beca-4d3d-8ab4-00c8dc2c2ded"
	static let groceries = "fc093a41-2d11-4d98-a211-e5db92205f23"
	static let october = Month(year: 2026, month: 10)

	// MARK: Add transaction

	@Test func escClosesAddTransactionWithoutAddingWhatWasTyped() async throws {
		try await withBudget { workspace in
			let before = try await rows(workspace, .account(accountId: Self.checking)).count
			workspace.sheet = .addTransaction
			let window = presentWorkspaceSheet(workspace)
			defer { window.close() }
			try await window.waitForTextFocus()
			try await window.type("Esc Payee")

			await window.press(.escape)

			#expect(await window.until { workspace.sheet == nil }, "Esc closes the dialog")
			#expect(window.center.entries.isEmpty)
			let after = try await rows(workspace, .account(accountId: Self.checking))
			#expect(after.count == before, "nothing was added")
			#expect(!after.contains { $0.payeeName == "Esc Payee" })
		}
	}

	@Test func returnInAddTransactionSavesWhatWasTypedAndCloses() async throws {
		try await withBudget { workspace in
			workspace.sheet = .addTransaction
			let window = presentWorkspaceSheet(workspace)
			defer { window.close() }
			try await window.waitForTextFocus()
			try await window.type("Return Payee")
			try await window.focusAmountField()
			try await window.type("12.34")

			await window.press(.return)

			#expect(await window.until { workspace.sheet == nil }, "Return saves and closes")
			let saved = try #require(try await rows(workspace, .account(accountId: Self.checking)).first { $0.payeeName == "Return Payee" })
			#expect(saved.amount == -1_234, "a payment of 12.34")
		}
	}

	@Test func aClickOutsideAddTransactionAfterTypingKeepsItOpen() async throws {
		try await withBudget { workspace in
			workspace.sheet = .addTransaction
			let window = presentWorkspaceSheet(workspace)
			defer { window.close() }
			try await window.waitForTextFocus()
			try await window.type("Kept Payee")
			_ = await window.until(0.5) { false }

			window.center.closeFromOutside(try #require(window.center.entries.last))

			#expect(await !window.until(1) { workspace.sheet == nil }, "what was typed is still there")
			await window.press(.escape)
			#expect(await window.until { workspace.sheet == nil }, "Esc still closes it")
		}
	}

	@Test func aClickOutsideAnUntouchedAddTransactionClosesIt() async throws {
		try await withBudget { workspace in
			workspace.sheet = .addTransaction
			let window = presentWorkspaceSheet(workspace)
			defer { window.close() }
			try await window.waitForTextFocus()

			window.center.closeFromOutside(try #require(window.center.entries.last))

			#expect(await window.until { workspace.sheet == nil })
		}
	}

	// MARK: Move money

	@Test func escClosesMoveMoneyWithoutMovingAnything() async throws {
		try await withBudget { workspace in
			let before = try await balances(workspace)
			let move = MoveMoneyModel(workspace: workspace, fromID: Self.checking)
			let window = TakeoverWindow { PresentedOnce(size: .medium) { MoveMoneySheet(model: move) } }
			defer { window.close() }
			try #require(await window.until { !move.accounts.isEmpty })
			move.toID = Self.savings
			try await window.focusAmountField()
			try await window.type("250")

			await window.press(.escape)

			#expect(await window.until { window.center.entries.isEmpty })
			#expect(try await balances(workspace) == before, "no transfer was made")
		}
	}

	@Test func returnInMoveMoneyMakesTheTransferBetweenBothAccounts() async throws {
		try await withBudget { workspace in
			let before = try await balances(workspace)
			let move = MoveMoneyModel(workspace: workspace, fromID: Self.checking)
			let window = TakeoverWindow { PresentedOnce(size: .medium) { MoveMoneySheet(model: move) } }
			defer { window.close() }
			try #require(await window.until { !move.accounts.isEmpty })
			move.toID = Self.savings
			try await window.focusAmountField()
			try await window.type("250")

			await window.press(.return)

			#expect(await window.until { window.center.entries.isEmpty }, "Return saves and closes")
			let after = try await balances(workspace)
			#expect(after[Self.checking] == before[Self.checking].map { $0 - 25_000 })
			#expect(after[Self.savings] == before[Self.savings].map { $0 + 25_000 })
		}
	}

	// MARK: Move budget

	@Test func escClosesMoveBudgetAndEveryEnvelopeKeepsItsBudget() async throws {
		try await withScreen { screen, _ in
			let before = budgeted(screen)
			let window = TakeoverWindow { PresentedOnce(size: .small) { MoveBudgetSheet(screen: screen, from: Self.groceries) } }
			defer { window.close() }
			try await window.waitForTextFocus()
			try await window.type("40")

			await window.press(.escape)

			#expect(await window.until { window.center.entries.isEmpty })
			await screen.load()
			#expect(budgeted(screen) == before)
		}
	}

	@Test func pressingMoveBudgetTwiceMovesItOnce() async throws {
		try await withScreen { screen, _ in
			let groceries = try #require(budgeted(screen)[Self.groceries])
			let window = TakeoverWindow { PresentedOnce(size: .small) { MoveBudgetSheet(screen: screen, from: Self.groceries) } }
			defer { window.close() }
			try await window.waitForTextFocus()
			try await window.selectAllAndType("40")

			try await ConfirmButtonPressTests.press("moveBudget.move", times: 2, in: window)

			#expect(await window.until { window.center.entries.isEmpty })
			await screen.load()
			#expect(budgeted(screen)[Self.groceries] == groceries - 4_000)
		}
	}

	@Test func returnInMoveBudgetMovesTheTypedAmountToToBudget() async throws {
		try await withScreen { screen, _ in
			let groceries = try #require(budgeted(screen)[Self.groceries])
			let toBudget = try #require(screen.sheet?.toBudget)
			let window = TakeoverWindow { PresentedOnce(size: .small) { MoveBudgetSheet(screen: screen, from: Self.groceries) } }
			defer { window.close() }
			try await window.waitForTextFocus()
			try await window.selectAllAndType("40")

			await window.press(.return)

			#expect(await window.until { window.center.entries.isEmpty }, "Return moves and closes")
			await screen.load()
			#expect(budgeted(screen)[Self.groceries] == groceries - 4_000)
			#expect(screen.sheet?.toBudget == toBudget + 4_000)
		}
	}

	// MARK: Deleting from a register, and the undo toast

	@Test func escOnTheDeleteConfirmKeepsTheTransaction() async throws {
		try await withBudget { workspace in
			let register = RegisterModel(workspace: workspace, scope: .account(accountId: Self.checking))
			await register.load()
			let row = try #require(register.loadedRows.first { !$0.isTransfer && !$0.reconciled })
			let deleting = Deleting(rows: [row])
			let toasts = ToastCenter()
			let window = TakeoverWindow { DeletionHost(deleting: deleting, register: register, workspace: workspace).environment(toasts) }
			defer { window.close() }
			try #require(await window.until { window.center.isActive }, "the confirm shows first")

			await window.press(.escape)

			#expect(await window.until { !window.center.isActive })
			#expect(deleting.rows.isEmpty)
			#expect(try await rows(workspace, .account(accountId: Self.checking)).contains { $0.id == row.id }, "Esc deletes nothing")
			#expect(toasts.current == nil)
		}
	}

	@Test func returnOnTheDeleteConfirmDeletesAndTheToastUndoesItExactlyOnce() async throws {
		try await withBudget { workspace in
			let earlier: Int64 = 22_200
			try #require(await workspace.perform(.setBudget(month: Self.october, categoryId: Self.groceries, amount: earlier)))
			let register = RegisterModel(workspace: workspace, scope: .account(accountId: Self.checking))
			await register.load()
			let row = try #require(register.loadedRows.first { !$0.isTransfer && !$0.reconciled })
			let deleting = Deleting(rows: [row])
			let toasts = ToastCenter()
			let window = TakeoverWindow { DeletionHost(deleting: deleting, register: register, workspace: workspace).environment(toasts) }
			defer { window.close() }
			try #require(await window.until { window.center.isActive })

			await window.press(.return)

			#expect(await window.until { toasts.current != nil }, "the toast offers Undo")
			#expect(toasts.current?.message == "Deleted the transaction")
			#expect(!(try await rows(workspace, .account(accountId: Self.checking)).contains { $0.id == row.id }))

			async let first: Void = toasts.undoCurrent()
			async let second: Void = toasts.undoCurrent()
			_ = await (first, second)
			#expect(try await rows(workspace, .account(accountId: Self.checking)).contains { $0.id == row.id }, "Undo brings the transaction back")
			#expect(try await groceriesBudgeted(workspace) == earlier, "a second press takes back nothing older")
			#expect(toasts.current == nil)
		}
	}

	@Test func theToastsUndoLeavesTheRegisterExactlyAsCommandZDoes() async throws {
		for viaToast in [true, false] {
			try await withBudget { workspace in
				let register = RegisterModel(workspace: workspace, scope: .account(accountId: Self.checking))
				await register.load()
				let chosen = Array(register.loadedRows.filter { !$0.isTransfer && !$0.reconciled }.prefix(2))
				try #require(chosen.count == 2)
				let before = try await rows(workspace, .account(accountId: Self.checking))
				let deleting = Deleting(rows: chosen)
				let toasts = ToastCenter()
				let window = TakeoverWindow { DeletionHost(deleting: deleting, register: register, workspace: workspace).environment(toasts) }
				defer { window.close() }
				try #require(await window.until { window.center.isActive })
				await window.press(.return)
				try #require(await window.until { toasts.current != nil })
				#expect(toasts.current?.message == "Deleted 2 transactions")
				#expect(try await rows(workspace, .account(accountId: Self.checking)).count == before.count - 2)
				if viaToast {
					await toasts.undoCurrent()
				} else {
					await workspace.undo()
				}
				let after = try await rows(workspace, .account(accountId: Self.checking))
				let path = viaToast ? "the toast's Undo" : "⌘Z"
				#expect(after.map(\.id) == before.map(\.id), "\(path) brings both rows back where they were")
				#expect(after.map(\.amount) == before.map(\.amount), "\(path)")
				#expect(after.map(\.categoryId) == before.map(\.categoryId), "\(path)")
			}
		}
	}

	/// A delete the core refuses must not leave a toast behind: its Undo would
	/// take back whatever the person changed before, which they never asked for.
	/// Here the row went before Delete was pressed (another window, an undo,
	/// a reload); any refusal reaches the same path.
	@Test func aDeleteThatFailsOffersNoUndoThatWouldTakeBackAnEarlierChange() async throws {
		try await withBudget { workspace in
			let register = RegisterModel(workspace: workspace, scope: .account(accountId: Self.checking))
			await register.load()
			let row = try #require(register.loadedRows.first { !$0.isTransfer && !$0.reconciled })
			let deleting = Deleting(rows: [row])
			let toasts = ToastCenter()
			let window = TakeoverWindow { DeletionHost(deleting: deleting, register: register, workspace: workspace).environment(toasts) }
			defer { window.close() }
			try #require(await window.until { window.center.isActive }, "Delete this transaction? is showing")

			#expect(await workspace.perform(.deleteTransactions(transactionIds: [row.id])), "the row goes elsewhere while the confirm shows")
			#expect(await workspace.perform(.setBudget(month: Self.october, categoryId: Self.groceries, amount: 33_300)), "and the person's last change is a budget edit")
			let steps = workspace.stepCount
			await window.press(.return)
			await window.settle(1)
			#expect(workspace.stepCount == steps, "the core refused the delete, so nothing new can be undone")

			let offered = toasts.current?.message
			await toasts.undoCurrent()
			let groceries = try await groceriesBudgeted(workspace)
			#expect(offered == nil, "no toast for a delete that didn't happen, but it says: \(offered ?? "")")
			#expect(groceries == 33_300, "the toast's Undo took back the budget edit the person made before")
		}
	}

	// MARK: Goal close

	@Test func escLeavesTheGoalOpenAndReturnClosesIt() async throws {
		try await withBudget { workspace in
			let goals = GoalsScreenModel(workspace: workspace)
			await goals.load()
			try #require(await goals.create(name: "Bike", target: 60_000, date: nil, icon: nil, color: nil))
			await goals.load()
			let goal = try #require(goals.goals.first { $0.name == "Bike" && $0.state != .closed })
			let first = TakeoverWindow { PresentedOnce(size: .medium) { BudgetSplit(goals.closer(for: goal)) } }
			try #require(await first.until { first.center.isActive })
			await first.settle(0.5)
			await first.press(.escape)
			#expect(await first.until { !first.center.isActive })
			first.close()
			await goals.load()
			#expect(goals.goals.first { $0.id == goal.id }?.state == .active, "Esc closes the dialog, not the goal")

			let closer = goals.closer(for: goal)
			let second = TakeoverWindow { PresentedOnce(size: .medium) { BudgetSplit(closer) } }
			defer { second.close() }
			try #require(await second.until { second.center.isActive && closer.canSave }, "Close Goal is ready")
			await second.settle(0.8)
			await second.press(.return)
			#expect(await second.until { !second.center.isActive }, "Return closes the goal and the dialog")
			await goals.load()
			#expect(goals.goals.first { $0.id == goal.id }?.state == .closed)
		}
	}

	// MARK: Bill editor at the smallest window

	/// A 900 × 560 window, under the 927 minimum. The editor's card must fit inside it,
	/// its body must scroll, and Save must stay on screen.
	@Test func theBillEditorFitsAndScrollsInA560TallWindow() async throws {
		try await withBudget { workspace in
			let bills = BillsModel(workspace: workspace)
			await bills.load()
			await bills.startNew(.bill)
			let editing = try #require(bills.editing)
			let window = TakeoverWindow(size: CGSize(width: 900, height: 560)) {
				PresentedOnce(size: .medium) { BillEditor(model: bills, editing: editing) }
			}
			defer { window.close() }
			try #require(await window.until { window.center.isActive })
			await window.settle(0.8)

			let scroll = try #require(window.scrollViews().max { $0.frame.height < $1.frame.height }, "the editor's body is a scroll view")
			let document = try #require(scroll.documentView)
			#expect(document.frame.height > scroll.contentView.bounds.height + 1, "the form is taller than the space, so it scrolls: \(document.frame.height) in \(scroll.contentView.bounds.height)")
			let card = scroll.convert(scroll.bounds, to: window.host)
			#expect(card.minY >= 0 && card.maxY <= window.host.bounds.height, "the body sits inside the window: \(card)")
			let footer = TakeoverDialog<EmptyView, EmptyView>.footerHeight
			let title = TakeoverDialog<EmptyView, EmptyView>.titleHeight
			#expect(card.minY - title >= 0, "the title row is on screen: \(card)")
			#expect(card.maxY + footer <= window.host.bounds.height, "the footer with Save is on screen: \(card)")
		}
	}

	// MARK: Helpers

	private func presentWorkspaceSheet(_ workspace: WorkspaceModel) -> TakeoverWindow {
		TakeoverWindow {
			Color.clear.takeover(item: Binding(get: { workspace.sheet }, set: { workspace.sheet = $0 }), size: .medium) { sheet in
				switch sheet {
				case .addTransaction: TransactionSheet(workspace: workspace, accountID: Self.checking)
				case .moveMoney: MoveMoneySheet(workspace: workspace, fromID: Self.checking)
				default: EmptyView()
				}
			}
		}
	}

	private func rows(_ workspace: WorkspaceModel, _ scope: RegisterScope) async throws -> [RegisterRow] {
		let filter = RegisterFilter(search: nil, status: nil, from: nil, to: nil, categoryId: nil, payeeId: nil, uncategorized: false)
		return try #require(await workspace.report {
			try await $0.register(scope, filter: filter, sort: RegisterSort(key: .date, ascending: false), offset: 0, limit: 100_000)
		}).rows
	}

	private func balances(_ workspace: WorkspaceModel) async throws -> [String: Int64] {
		let list = try #require(await workspace.report { try await $0.accounts() })
		return Dictionary(uniqueKeysWithValues: list.accounts.map { ($0.id, $0.total) })
	}

	private func groceriesBudgeted(_ workspace: WorkspaceModel) async throws -> Int64? {
		let screen = BudgetScreenModel(workspace: workspace, month: Self.october)
		await screen.load()
		return budgeted(screen)[Self.groceries]
	}

	private func budgeted(_ screen: BudgetScreenModel) -> [String: Int64] {
		Dictionary(uniqueKeysWithValues: (screen.sheet?.groups ?? []).flatMap(\.envelopes).map { ($0.id, $0.budgeted) })
	}

	private func withScreen(_ body: (BudgetScreenModel, WorkspaceModel) async throws -> Void) async throws {
		try await withBudget { workspace in
			let screen = BudgetScreenModel(workspace: workspace, month: Self.october)
			await screen.load()
			try await body(screen, workspace)
		}
	}

	private func withBudget(_ body: (WorkspaceModel) async throws -> Void) async throws {
		let budgets = URL.temporaryDirectory.appending(path: "veritas-takeover-\(UUID().uuidString)", directoryHint: .isDirectory)
		defer { try? FileManager.default.removeItem(at: budgets) }
		let (library, panels) = RealBudgets.library(in: budgets)
		let workspace = WorkspaceModel(library: library, localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), panels: panels)
		await workspace.importActualZip(RealBudgets.fixture("all-features"))
		do {
			try #require(workspace.phase == .open)
			try await body(workspace)
		} catch {
			await workspace.closeBudget()
			throw error
		}
		await workspace.closeBudget()
	}
}

@MainActor @Observable
private final class Deleting {
	var rows: [RegisterRow]
	init(rows: [RegisterRow]) { self.rows = rows }
}

/// The register's delete confirmation, as `RegisterDeletion` attaches it to the table.
private struct DeletionHost: View {
	@Bindable var deleting: Deleting
	let register: RegisterModel
	let workspace: WorkspaceModel

	var body: some View {
		Color.clear.confirmsDeletion(of: $deleting.rows, payments: [], in: register, workspace: workspace)
	}
}
