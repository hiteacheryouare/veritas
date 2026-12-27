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
@Suite(.serialized)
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
			await window.settle(0.5)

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
			bills.editing?.draft.accountId = J.checking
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

	/// The confirm closes in the same turn its button runs, so the delete can't read which one was asked about afterwards.
	@Test func confirmingADeleteDeletesTheOneAskedAboutAndOffersUndo() async throws {
		try await withAllFeaturesBudget { workspace in
			let bills = BillsModel(workspace: workspace)
			await bills.load()
			let bill = try #require(bills.bills.first { $0.state == .active })
			let toasts = ToastCenter.held()
			let window = TakeoverWindow { Color.clear.modifier(BillDialogs(model: bills)).environment(toasts) }
			defer { window.close() }
			bills.askToDelete(bill.id)
			try #require(await window.until { window.center.isActive })
			await window.settle(0.5)

			try await ConfirmButtonPressTests.press("bill.\(bill.id).confirmDelete", in: window)

			#expect(await window.until { toasts.current != nil }, "the toast offers Undo")
			#expect(bills.bill(bill.id) == nil)
			#expect(toasts.current?.message.contains(bill.shownName) == true)
			await toasts.undoCurrent()
			await bills.load()
			#expect(bills.bill(bill.id) == bill, "Undo brings back the same one")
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
			await window.settle(0.8)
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
		await window.settle(0.8)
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
