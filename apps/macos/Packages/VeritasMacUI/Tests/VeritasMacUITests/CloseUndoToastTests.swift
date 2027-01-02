import SwiftUI
import Testing
import VeritasCore
@testable import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// Closing an account, ending a bill and closing a goal offer the undo toast
/// (design/system.md, toasts), on the real core (fixtures/synthetic/all-features).
/// The sheets are pressed with Return in a real takeover, and the bill rows' End
/// runs the helper both rows call. Each is one step, so Undo puts back everything it did.
@MainActor
@Suite(.serialized, .processGlobals)
struct CloseUndoToastTests {
	typealias J = TakeoverJourneyTests

	@Test func closingAnAccountOffersUndoAndUndoReopensIt() async throws {
		try await withAllFeaturesBudget { workspace in
			let accounts = AccountsModel(workspace: workspace)
			await accounts.load()
			let savings = try #require(accounts.open.first { $0.id == J.savings })
			let checking = try #require(accounts.open.first { $0.id == J.checking })
			try #require(savings.total != 0, "a balance that has to move")
			let steps = workspace.stepCount
			let toasts = ToastCenter.held()
			let window = TakeoverWindow {
				PresentedOnce(size: .small) { CloseAccountSheet(model: accounts, account: savings, workspace: workspace, destination: checking.id) }
					.environment(toasts)
			}
			defer { window.close() }
			try #require(await window.until { window.center.isActive })

			await window.press(.return)

			#expect(await window.until { toasts.current != nil }, "Return closes the account and offers Undo")
			#expect(toasts.current?.message == "Closed \(savings.name)")
			#expect(await window.until { !window.center.isActive }, "and the dialog goes")
			await accounts.load()
			#expect(workspace.stepCount == steps + 1, "closing is one step")
			#expect(accounts.closed.contains { $0.id == savings.id })

			await toasts.undoCurrent()
			await accounts.load()
			#expect(accounts.open.contains { $0.id == savings.id }, "Undo reopens the account")
			#expect(accounts.open.first { $0.id == J.savings }?.total == savings.total)
			#expect(accounts.open.first { $0.id == J.checking }?.total == checking.total, "and takes back the transfer")
			#expect(toasts.current == nil)
		}
	}

	@Test func endingABillOffersUndoAndUndoStartsItAgain() async throws {
		try await withAllFeaturesBudget { workspace in
			let bills = BillsModel(workspace: workspace)
			await bills.load()
			let bill = try #require(bills.bills.first { $0.state == .active })
			let name = try #require(bill.displayName ?? bill.name ?? bill.payeeName)
			let toasts = ToastCenter.held()

			await bills.endOfferingUndo(bill.id, toasts: toasts)
			#expect(bills.bills.first { $0.id == bill.id }?.state != .active)
			#expect(toasts.current?.message == "Ended \(name)")
			#expect(toasts.current?.icon == .archived, "its history stays")

			await toasts.undoCurrent()
			await bills.load()
			#expect(bills.bills.first { $0.id == bill.id }?.state == .active, "Undo starts the bill again")
		}
	}

	@Test func endingABillWithNoNameOrPayeeCallsItTheBill() async throws {
		try await withAllFeaturesBudget { workspace in
			let bills = BillsModel(workspace: workspace)
			await bills.load()
			let before = Set(bills.bills.map(\.id))
			await bills.startNew(.bill)
			bills.editing?.own = .account(accountId: J.checking)
			bills.editing?.draft.amount = .exact(amount: 1_500)
			try #require(await bills.save(), "a bill with only an account and an amount")
			let bill = try #require(bills.bills.first { !before.contains($0.id) })
			try #require(bill.displayName == nil && bill.name == nil && bill.payeeName == nil, "it has nothing to be called by")
			let toasts = ToastCenter.held()

			await bills.endOfferingUndo(bill.id, toasts: toasts)

			#expect(toasts.current?.message == "Ended the bill")
			await toasts.undoCurrent()
			await bills.load()
			#expect(bills.bills.first { $0.id == bill.id }?.state == .active)
		}
	}

	@Test func deletingABillDeletesItAtOnceAndUndoBringsBackTheSameOne() async throws {
		try await withAllFeaturesBudget { workspace in
			let bills = BillsModel(workspace: workspace)
			await bills.load()
			let bill = try #require(bills.bills.first { $0.state == .active })
			let toasts = ToastCenter.held()

			await bills.deleteOfferingUndo(bill.id, toasts: toasts)

			#expect(bills.bill(bill.id) == nil)
			#expect(toasts.current?.message.contains(bill.shownName) == true)
			await toasts.undoCurrent()
			await bills.load()
			#expect(bills.bill(bill.id) == bill)
		}
	}

	@Test func newsFromTheSameDeleteNeverTakesItsToastsPlace() async throws {
		try await withAllFeaturesBudget { workspace in
			let register = RegisterModel(workspace: workspace, scope: .all)
			await register.load()
			let transfer = try #require(register.loadedRows.first { $0.isTransfer && !$0.reconciled })
			let plain = try #require(register.loadedRows.first { !$0.isTransfer && $0.lines.isEmpty && !$0.reconciled })
			let toasts = ToastCenter.held()

			await RegisterDeletion.delete([transfer], from: register, in: workspace, toasts: toasts).value
			let said = try #require(toasts.current?.message)
			#expect(said.hasPrefix("Deleted the transaction and "))
			#expect(toasts.current?.icon == .deleted)
			toasts.offerUndo("Brought back Corner Coffee", icon: .added, in: workspace, step: workspace.stepCount)
			#expect(toasts.current?.message == said)

			await RegisterDeletion.delete([plain], from: register, in: workspace, toasts: toasts).value
			#expect(toasts.current?.message == "Deleted the transaction", "a later change has its own toast, and a plain row says only that")
		}
	}

	@Test func savingAnotherTypeInTheEditorSaysWhichPageItWentTo() async throws {
		try await withAllFeaturesBudget { workspace in
			let bills = BillsModel(workspace: workspace)
			await bills.load()
			let bill = try #require(bills.bills.first { $0.filing == .bill && $0.draft != nil && $0.state == .active })
			let toasts = ToastCenter.held()
			let window = TakeoverWindow { Color.clear.modifier(BillDialogs(model: bills)).environment(toasts) }
			defer { window.close() }
			await bills.edit(bill)
			bills.editing?.pickedFiling = .scheduled
			try #require(await window.until { window.center.isActive })
			await window.settle(0.5)

			try await ConfirmButtonPressTests.press("billEditor.save", in: window)

			#expect(await window.until { toasts.current != nil }, "\(String(describing: bills.editing?.problem))")
			#expect(toasts.current?.message == BillWords.moved(bill.nameInSentence, to: .scheduled))
			await toasts.undoCurrent()
			await bills.load()
			#expect(bills.bill(bill.id)?.filing == .bill)
		}
	}

	/// The keys on Bills wait for the Mark Paid popover, so one that has lost its card mustn't stay open.
	@Test func markPaidClosesWhenItsCardGoes() async throws {
		try await withAllFeaturesBudget { workspace in
			let bills = BillsModel(workspace: workspace)
			await bills.load()
			let card = try #require(bills.cards.first)
			let paying = PayingBox(card)
			let window = TakeoverWindow { Color.clear.modifier(PayingFollowsCards(paying: Binding(get: { paying.card }, set: { paying.card = $0 }), model: bills)) }
			defer { window.close() }
			await window.settle(0.2)
			#expect(paying.card == card)
			#expect(await bills.pause(card.billId))
			#expect(await window.until { paying.card == nil })
		}
	}

	/// Cancel while the first bill is still being checked, then open a second: the first isn't paid and the second stays open.
	@Test func aSaveThatEndsLateLeavesTheNextBillsDialogOpen() async throws {
		try await withAllFeaturesBudget { workspace in
			let reader = HeldReader()
			let bills = BillsModel(workspace: workspace, reader: reader)
			await bills.load()
			let payee = try #require(bills.names.payees.first { $0.transferAccountId == nil }).id
			let envelopes = bills.names.categoryGroups.filter { !$0.hidden && !$0.isIncome }.flatMap(\.envelopes).filter { !$0.hidden }.map(\.id)
			try #require(envelopes.count > 1)
			var cards: [BillCard] = []
			for name in ["Amber share", "Birch share"] {
				await bills.startNew(.bill)
				bills.editing?.draft.name = name
				bills.editing?.other = bills.names.party(payee)
				bills.editing?.own = .account(accountId: J.checking)
				bills.editing?.draft.amount = .exact(amount: 20_000)
				bills.editing?.draft.lines = [
					BillLine(amount: nil, payeeId: nil, categoryId: envelopes[0], notes: nil), BillLine(amount: 8_000, payeeId: nil, categoryId: envelopes[1], notes: nil)
				]
				try #require(await bills.save(), "\(bills.editing?.problem ?? "")")
				cards.append(try #require(bills.cards.first { $0.name == name && $0.divides }))
			}
			let (first, second) = (cards[0], cards[1])
			let paying = PayingBox(first)
			let window = TakeoverWindow { Color.clear.modifier(PayingFollowsCards(paying: Binding(get: { paying.card }, set: { paying.card = $0 }), model: bills)) }
			defer { window.close() }
			try #require(await window.until { window.center.isActive })
			_ = try await ConfirmButtonPressTests.enabled("bill.\(first.billId).pay.confirm", in: window)
			await window.settle(0.5)

			reader.holdNext()
			try await ConfirmButtonPressTests.press("bill.\(first.billId).pay.confirm", in: window)
			try #require(await window.until { reader.isHolding }, "the first bill is being checked")
			try await ConfirmButtonPressTests.press("bill.\(first.billId).pay.cancel", in: window)
			try #require(await window.until { !window.center.isActive })
			paying.card = second
			try #require(await window.until { window.center.isActive })
			_ = try await ConfirmButtonPressTests.find("bill.\(second.billId).pay.confirm", in: window)
			let open = window.center.entries.map(\.id)

			reader.release()
			#expect(await !window.until(1) { bills.card(first.billId)?.date != first.date }, "Cancel took the press back")
			#expect(paying.card == second)
			#expect(window.center.entries.map(\.id) == open, "the same dialog, with what was typed in it")
			try await ConfirmButtonPressTests.press("bill.\(second.billId).pay.cancel", in: window)
			#expect(await window.until { paying.card == nil && !window.center.isActive }, "and its own Cancel closes it")
		}
	}

	/// The core's own reading of amounts, with one held until it's let go.
	private final class HeldReader: AmountReader, @unchecked Sendable {
		private let core = CoreAmountReader()
		private let lock = NSLock()
		private var holdsNext = false
		private var held: CheckedContinuation<Void, Never>?

		var isHolding: Bool { lock.withLock { held != nil } }

		func holdNext() { lock.withLock { holdsNext = true } }

		func release() {
			let waiting = lock.withLock {
				defer { held = nil }
				return held
			}
			waiting?.resume()
		}

		func editText(_ amount: Int64, style: NumberStyle) -> String { core.editText(amount, style: style) }
		func fieldText(original: String, typed: String) -> String { core.fieldText(original: original, typed: typed) }

		func evaluate(_ text: String, style: NumberStyle) async throws -> Int64 {
			let holds = lock.withLock {
				defer { holdsNext = false }
				return holdsNext
			}
			if holds { await withCheckedContinuation { waiting in lock.withLock { held = waiting } } }
			return try await core.evaluate(text, style: style)
		}
	}

	@MainActor @Observable
	final class PayingBox {
		var card: BillCard?
		init(_ card: BillCard) { self.card = card }
	}

	@Test func savingFromTheIconPickerSetsTheIconOfTheOneItWasOpenedFor() async throws {
		try await withAllFeaturesBudget { workspace in
			let bills = BillsModel(workspace: workspace)
			await bills.load()
			let bill = try #require(bills.bills.first { $0.state == .active })
			let window = TakeoverWindow { Color.clear.modifier(BillDialogs(model: bills)) }
			defer { window.close() }
			bills.pickingIcon = bill.id
			try #require(await window.until { window.center.isActive })
			await window.settle(0.5)
			try await ConfirmButtonPressTests.press("iconPicker.symbol.drop", in: window)
			try await ConfirmButtonPressTests.press("iconPicker.save", in: window)
			#expect(await window.until { bills.bill(bill.id)?.icon == "drop" })
			#expect(await window.until { bills.pickingIcon == nil }, "and the picker closes")
		}
	}

	@Test func closingAGoalOffersUndoAndUndoReopensIt() async throws {
		try await withAllFeaturesBudget { workspace in
			let (goals, goal) = try await bike(in: workspace)
			let toasts = ToastCenter.held()
			try await closeWithReturn(goal, goals: goals, toasts: toasts)
			#expect(toasts.current?.message == "Closed \(goal.name)")
			await goals.load()
			#expect(goals.goals.first { $0.id == goal.id }?.state == .closed)

			await toasts.undoCurrent()
			await goals.load()
			#expect(goals.goals.first { $0.id == goal.id }?.state == goal.state, "Undo reopens the goal")
		}
	}

	@Test func aStepAfterTheCloseLeavesTheToastsUndoAlone() async throws {
		try await withAllFeaturesBudget { workspace in
			let (goals, goal) = try await bike(in: workspace)
			let toasts = ToastCenter.held()
			try await closeWithReturn(goal, goals: goals, toasts: toasts)
			try #require(await workspace.perform(.setBudget(month: J.october, categoryId: J.groceries, amount: 22_200)))
			let steps = workspace.stepCount

			await toasts.undoCurrent()
			#expect(workspace.stepCount == steps, "the toast's Undo would take back the later change, so it does nothing")
			await goals.load()
			#expect(goals.goals.first { $0.id == goal.id }?.state == .closed)
		}
	}

	@Test func tryAgainFinishesACloseThatCouldNotBeSaved() async throws {
		try await withAllFeaturesBudget { workspace in
			let (goals, goal) = try await bike(in: workspace)
			let toasts = ToastCenter.held()
			let steps = workspace.stepCount
			let window = TakeoverWindow {
				PresentedOnce(size: .medium) { BudgetSplit(goals.closer(for: goal)) }
					.environment(toasts)
			}
			defer { window.close() }
			try #require(await window.until { window.center.isActive })
			workspace.sampleWriteFailure = .Storage(message: "disk I/O error")
			await window.press(.return)
			try #require(await window.until { workspace.alert != nil })
			#expect(workspace.alert?.offersRetry == true)
			#expect(window.center.isActive && toasts.current == nil && workspace.stepCount == steps, "nothing was closed")

			workspace.alert = nil
			await workspace.retryFailedAction()

			#expect(workspace.stepCount == steps + 1, "one undo step")
			#expect(await window.until { !window.center.isActive }, "the dialog goes")
			#expect(await window.until { toasts.current != nil })
			await goals.load()
			#expect(goals.goals.first { $0.id == goal.id }?.state == .closed)
		}
	}

	private func bike(in workspace: WorkspaceModel) async throws -> (GoalsScreenModel, GoalSummary) {
		let goals = GoalsScreenModel(workspace: workspace)
		await goals.load()
		try #require(await goals.create(name: "Bike", target: 60_000, date: nil, icon: nil, color: nil))
		await goals.load()
		return (goals, try #require(goals.goals.first { $0.name == "Bike" && $0.state != .closed }))
	}

	private func closeWithReturn(_ goal: GoalSummary, goals: GoalsScreenModel, toasts: ToastCenter) async throws {
		let window = TakeoverWindow {
			PresentedOnce(size: .medium) { BudgetSplit(goals.closer(for: goal)) }
				.environment(toasts)
		}
		defer { window.close() }
		try #require(await window.until { window.center.isActive })
		await window.press(.return)
		try #require(await window.until { toasts.current != nil }, "Return closes the goal and offers Undo")
		#expect(await window.until { !window.center.isActive })
	}
}

extension ToastCenter {
	/// A toast the pointer rests on stays until Undo, however slow the runner.
	static func held() -> ToastCenter {
		let toasts = ToastCenter()
		toasts.isHovered = true
		return toasts
	}
}
