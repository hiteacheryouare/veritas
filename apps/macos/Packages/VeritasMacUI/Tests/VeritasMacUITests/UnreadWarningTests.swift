import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
@testable import VeritasKit
@testable import VeritasMacUI

/// On a busy Mac a Return can land just before a warning is known or just after, and it isn't drawn either way.
/// Save never goes past one, wherever a dialog warns.
@MainActor
@Suite(.serialized, .processGlobals)
struct UnreadWarningTests {
	private typealias Press = ConfirmButtonPressTests
	private typealias J = TakeoverJourneyTests
	private static let diningOut = "fffcd498-80e7-4984-b378-87cee6b5625c"
	private static let funMoney = "b07b454d-836a-4659-877c-e69391584e6b"
	private static let household = "e2dcc389-9fe5-4b1f-93d6-0099cd592c17"
	private static let emergencyFund = "b8070040-5368-407b-b9e7-f6dabe59b7a8"

	enum Order: CaseIterable { case justBefore, justAfter }

	private func shown(_ view: some View, _ size: TakeoverSize = .medium) -> TakeoverWindow {
		TakeoverWindow { PresentedOnce(size: size) { view } }
	}

	/// Space on a button Return isn't for.
	private func pressing(_ identifier: String, in window: TakeoverWindow, _ clock: PinnedClock) -> () -> Bool {
		{
			guard let button = Press.element(identifier, in: window.host), Press.isEnabled(button) else { return false }
			let key = NSEvent.keyEvent(
				with: .keyDown, location: .zero, modifierFlags: [], timestamp: clock.now, windowNumber: window.window.windowNumber, context: nil,
				characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49
			)
			NSApp.setValue(key, forKey: "currentEvent")
			_ = button.perform(NSSelectorFromString("accessibilityPerformPress"))
			NSApp.setValue(nil, forKey: "currentEvent")
			return true
		}
	}

	/// Presses Return around `check`, which is what makes the warning known, and nothing is drawn in between.
	/// `type` can come up drawn on a slow Mac, so a key no button took starts over from `reset`.
	private func returnNeverSavesUnread(
		_ order: Order, in window: TakeoverWindow, of workspace: WorkspaceModel, clock: PinnedClock, save: String, warning: String,
		reset: () async -> Void = {}, type: () -> Void = {}, check: () async -> Void, isClosed: (() -> Bool)? = nil, press: (() -> Bool)? = nil
	) async throws {
		let press = press ?? { window.keyDown(.return, at: clock.now) }
		let isClosed = isClosed ?? { window.center.entries.isEmpty }
		_ = try await Press.enabled(save, in: window)
		let steps = workspace.stepCount
		var isPressed = false
		for _ in 0..<20 where !isPressed {
			await reset()
			await window.settle(0.6)
			clock.moveOn()
			type()
			if order == .justAfter { await check() }
			isPressed = press()
			if order == .justBefore { await check() }
		}
		try #require(isPressed)
		await window.settle(0.5)
		#expect(!isClosed() && workspace.stepCount == steps, "nobody has seen the warning yet")
		_ = try await Press.find(warning, in: window)

		clock.moveOn()
		_ = await window.until(60, press)
		#expect(await window.until(20, isClosed) && workspace.stepCount == steps + 1, "a Return of its own saves")
	}

	// MARK: Interest counted twice

	@Test(arguments: Order.allCases) func moveMoney(_ order: Order) async throws {
		try await InterestScreens.on {
			try await PinnedClock.hold { clock in
				let (workspace, pay) = try await InterestScreens.moveCountedTwice()
				pay.interestCategoryID = "interest"
				pay.interest.type("0")
				await pay.refreshPreview()
				try #require(pay.canSave && pay.countedTwice == nil)
				let window = shown(MoveMoneySheet(model: pay))
				defer { window.close() }
				try await returnNeverSavesUnread(
					order, in: window, of: workspace, clock: clock, save: "moveMoney.save", warning: "moveMoney.countedTwice",
					reset: {
						pay.interest.type("0")
						await pay.refreshPreview()
					},
					type: { pay.interest.type("100.00") }, check: pay.refreshPreview
				)
			}
		}
	}

	@Test(arguments: Order.allCases) func markPaid(_ order: Order) async throws {
		try await InterestScreens.on {
			try await PinnedClock.hold { clock in
				let (bills, pay) = try await InterestScreens.billCountedTwice()
				let interest = try #require(pay.lines.first { $0.value.part == .interest }?.field)
				let reset = {
					interest.type("0")
					await pay.refresh()
				}
				await reset()
				try #require(pay.canSave && pay.countedTwice.isEmpty)
				let window = shown(BillPaySheet(pay: pay, model: bills))
				defer { window.close() }
				try await returnNeverSavesUnread(
					order, in: window, of: bills.workspace, clock: clock, save: "bill.car.pay.confirm", warning: "bill.car.pay.warning.\(try #require(pay.sections.first).id)",
					reset: reset, type: { interest.type("60.00") }, check: pay.refresh
				)
			}
		}
	}

	@Test(arguments: Order.allCases) func addTransaction(_ order: Order) async throws {
		try await InterestScreens.on {
			try await PinnedClock.hold { clock in
				let workspace = try await InterestScreens.workspace(.plain)
				let editor = TransactionEditorModel(workspace: workspace, accountID: "carloan")
				await editor.load()
				let window = shown(TransactionSheet(model: editor))
				defer { window.close() }
				try await returnNeverSavesUnread(
					order, in: window, of: workspace, clock: clock, save: "transaction.save", warning: "transaction.countedElsewhere",
					reset: {
						editor.typePayee("Lakeshore")
						editor.typeAmount("42.00")
						await editor.refreshCounted()
					},
					type: { editor.typePayee("Interest charge") }, check: editor.refreshCounted
				)
			}
		}
	}

	// MARK: Rates and what they add

	/// Save asks about these itself, so the question is always known just before the next Return.
	@Test func aRateAboveAHundred() async throws {
		try await InterestScreens.on {
			try await PinnedClock.hold { clock in
				let workspace = try await InterestScreens.workspace(.waiting)
				let values = await InterestScreens.updateValues(workspace), row = try #require(values.rates.first)
				let window = shown(UpdateAllValuesSheet(model: values))
				defer { window.close() }
				try await returnNeverSavesUnread(
					.justAfter, in: window, of: workspace, clock: clock, save: "updateValues.save", warning: "updateValues.rateWarning.\(row.id)",
					reset: { row.text = "" }, type: { row.text = "425" }, check: { await values.save() }
				)
			}
			try await PinnedClock.hold { clock in
				let workspace = try await InterestScreens.workspace(.plain)
				let editor = await InterestScreens.page(workspace, "carloan").rateEditor()
				var isClosed = false
				let window = TakeoverWindow { RatePopover(model: editor) { isClosed = true } }
				defer { window.close() }
				try await returnNeverSavesUnread(
					.justAfter, in: window, of: workspace, clock: clock, save: "rate.confirm", warning: "rate.warning",
					reset: { editor.rateText = "" }, type: { editor.rateText = "425" }, check: { _ = await editor.save() }, isClosed: { isClosed }
				)
			}
			try await PinnedClock.hold { clock in
				let workspace = try await InterestScreens.workspace(.balanceDue)
				_ = await workspace.report { session in
					let store = (session as? StubSession)?.interestStore
					store?.found = FoundInterestRate(rateE8: 142_500_000, basis: .interestRate, method: .daily, isHigh: true)
					store?.onlyAdds = LoanInterestToAdd(first: "2026-10-31", last: "2026-10-31", total: 4_000)
				}
				let find = FindRateModel(
					workspace: workspace, accountID: "carloan", accountName: "Car loan", isLoan: true, balance: 900_000,
					finding: await InterestScreens.page(workspace, "savings").interest?.finding
				)
				find.balance.type("9,940.00")
				await find.workOut()
				let window = shown(FindRateSheet(model: find, chooseEnvelope: { _ in }) {}, .small)
				defer { window.close() }
				// Return works the numbers out again for a rate this high, so using it is a press of its own.
				try await returnNeverSavesUnread(
					.justAfter, in: window, of: workspace, clock: clock, save: "find.use", warning: "find.rateWarning", check: { _ = await find.use() },
					press: pressing("find.use", in: window, clock)
				)
			}
		}
	}

	@Test func aNewLoansRateAboveAHundred() async throws {
		try await withAllFeaturesBudget { workspace in
			try await PinnedClock.hold { clock in
				let accounts = AccountsModel(workspace: workspace)
				await accounts.load()
				let terms = accounts.loanTermsEditor()
				let window = shown(NewAccountSheet(model: accounts, kind: .personalLoan, loan: terms), .small)
				defer { window.close() }
				try await window.waitForTextFocus()
				try await window.type("Payday loan")
				try await returnNeverSavesUnread(
					.justAfter, in: window, of: workspace, clock: clock, save: "newAccount.add", warning: "loan.rateWarning",
					reset: { terms.rateText = "" }, type: { terms.rateText = "425" }, check: { _ = await terms.terms() }
				)
			}
		}
	}

	@Test func whatAStretchAdds() async throws {
		try await InterestScreens.on {
			try await PinnedClock.hold { clock in
				let workspace = try await InterestScreens.workspace(.notPaying)
				let store = try #require(await workspace.report { ($0 as? StubSession)?.interestStore } ?? nil)
				let rates = InterestRatesModel(workspace: workspace, accountID: "carloan", accountName: "Car loan", isLoan: true, canForgive: true)
				await rates.load()
				let editor = rates.edit(try #require(rates.rates?.stretches.first))
				var isClosed = false
				let window = TakeoverWindow { StretchPopover(editor: editor, model: rates) { isClosed = true } }
				defer { window.close() }
				try await returnNeverSavesUnread(
					.justAfter, in: window, of: workspace, clock: clock, save: "stretch.confirm", warning: "stretch.adds",
					type: { store.onlyAdds = LoanInterestToAdd(first: "2026-10-31", last: "2026-10-31", total: 4_000) }, check: { await rates.refreshAdds(editor) }, isClosed: { isClosed }
				)
			}
		}
	}

	// MARK: Moving an account on or off budget

	private struct FlipSheet: View {
		let accounts: AccountsModel

		var body: some View {
			if let confirm = accounts.flipConfirm { OffBudgetFlipSheet(model: accounts, confirm: confirm) }
		}
	}

	@Test func whatMovingAnAccountChanges() async throws {
		try await withAllFeaturesBudget { workspace in
			try await PinnedClock.hold { clock in
				let accounts = AccountsModel(workspace: workspace)
				await accounts.load()
				await accounts.requestFlip(J.checking)
				let drawn = try #require(accounts.flipConfirm)
				let window = shown(FlipSheet(accounts: accounts))
				defer { window.close() }
				_ = try await Press.enabled("flip.confirm", in: window)
				try #require(await workspace.perform(.addTransaction(transaction: TransactionDraft(
					id: nil, accountId: J.checking, date: "2026-10-20", amount: -4_200, payeeId: nil, payeeName: "Corner Shop", categoryId: J.groceries, notes: nil, cleared: false, splits: []
				))))
				try await returnNeverSavesUnread(
					.justAfter, in: window, of: workspace, clock: clock, save: "flip.confirm", warning: "flip.envelope",
					check: { await accounts.confirmFlip(having: drawn.linesToRead) }, isClosed: { accounts.flipConfirm == nil || accounts.flipConfirm == drawn }
				)
			}
		}
	}

	// MARK: Cards

	@Test(arguments: Order.allCases) func cardMoney(_ order: Order) async throws {
		try await withAllFeaturesBudget { workspace in
			try await PinnedClock.hold { clock in
				let model = CardMoneyModel(workspace: workspace, card: try await SaveAsksForWhatIsThereTests.giftCard(in: workspace), action: .load)
				model.source.kind = .bought
				model.source.paidFromID = J.checking
				model.source.chosenBudget = BudgetPlace(categoryId: nil)
				await model.load()
				let month = try #require(Month(date: WorkspaceModel.today()))
				let left = try #require(await workspace.budgetMonth(month)).toBudget
				try #require(await workspace.perform(.setBudget(month: month, categoryId: Self.funMoney, amount: 0)))
				if left < 100_00 { try #require(await workspace.perform(.setBudget(month: month, categoryId: Self.household, amount: left - 100_00))) }
				let window = shown(CardMoneySheet(model: model), .small)
				defer { window.close() }
				try await returnNeverSavesUnread(
					order, in: window, of: workspace, clock: clock, save: "cardMoney.save", warning: "cardMoney.warning",
					reset: {
						model.amount.type("1.00")
						await model.refreshPreview()
					},
					type: { model.amount.type("9000000.00") }, check: model.refreshPreview
				)
			}
		}
	}

	@Test(arguments: Order.allCases) func aCardsOtherEnvelope(_ order: Order) async throws {
		try await withAllFeaturesBudget { workspace in
			try await PinnedClock.hold { clock in
				let card = try await SaveAsksForWhatIsThereTests.giftCard(in: workspace)
				let form = CardFormModel(workspace: workspace, purpose: .edit(card)) { _, _ in "coffee" }
				await form.load()
				let window = shown(CardFormSheet(model: form))
				defer { window.close() }
				try await returnNeverSavesUnread(
					order, in: window, of: workspace, clock: clock, save: "cardForm.save", warning: "cardForm.envelopeChange",
					reset: {
						form.envelope = .existing(categoryId: card.envelopeId ?? "")
						await form.refreshBudget()
					},
					type: { form.envelope = .existing(categoryId: Self.diningOut) }, check: form.refreshBudget
				)
			}
		}
	}

	// MARK: The budget

	@Test(arguments: Order.allCases) func coveringAnEnvelope(_ order: Order) async throws {
		try await withAllFeaturesBudget { workspace in
			try await PinnedClock.hold { clock in
				let screen = BudgetScreenModel(workspace: workspace, month: J.october)
				await screen.load()
				for (id, target) in [(Self.diningOut, -1_000), (Self.funMoney, 0), (J.groceries, 5_000)] as [(String, Int64)] {
					let row = try #require(screen.envelope(id))
					try #require(await workspace.perform(.setBudget(month: J.october, categoryId: id, amount: row.budgeted - row.available + target)))
				}
				await screen.load()
				let cover = screen.coverSplitter(for: try #require(screen.envelope(Self.diningOut)), from: J.groceries)
				await cover.open()
				let row = try #require(cover.rows.first)
				let window = shown(BudgetSplit(cover))
				defer { window.close() }
				try await returnNeverSavesUnread(
					order, in: window, of: workspace, clock: clock, save: "split.confirm", warning: "split.warning.0",
					reset: {
						cover.setPlace(BudgetPlace(categoryId: J.groceries), for: row.id)
						await cover.refresh()
					},
					type: { cover.setPlace(BudgetPlace(categoryId: Self.funMoney), for: row.id) }, check: cover.refresh
				)
			}
		}
	}

	@Test(arguments: Order.allCases) func deletingAnEnvelopeWithItsHistory(_ order: Order) async throws {
		try await withAllFeaturesBudget { workspace in
			try await PinnedClock.hold { clock in
				let screen = BudgetScreenModel(workspace: workspace, month: J.october)
				await screen.load()
				await screen.setTaxBucket(Self.household, .charitable)
				await screen.setTaxBucket(J.groceries, .charitable)
				await screen.load()
				let taxBucket = try #require(await workspace.categoryHistory(Self.household)?.taxBucket)
				let model = DeleteMovingModel(screen: screen, envelope: try #require(screen.envelope(Self.household)), taxBucket: taxBucket)
				model.destination = J.groceries
				await model.refresh()
				let window = shown(DeleteMovingHistorySheet(model: model, transactions: 4, budgetedMonths: 2))
				defer { window.close() }
				try await Press.press("deleteMoving.understood", in: window)
				// Return doesn't delete, so this is the button's own press.
				try await returnNeverSavesUnread(
					order, in: window, of: workspace, clock: clock, save: "deleteMoving.delete", warning: "deleteMoving.taxWarning",
					reset: {
						model.destination = J.groceries
						await model.refresh()
					},
					type: { model.destination = Self.diningOut }, check: model.refresh,
					press: pressing("deleteMoving.delete", in: window, clock)
				)
			}
		}
	}

	// MARK: Bills and payments

	@Test func aBillWhoseConditionItsNewAmountCanNeverMeet() async throws {
		try await withAllFeaturesBudget { workspace in
			try await PinnedClock.hold { clock in
				let bills = BillsModel(workspace: workspace)
				await bills.load()
				await bills.startNew(.bill)
				bills.editing?.draft.name = "Amber lamp"
				bills.editing?.own = .account(accountId: J.checking)
				bills.editing?.draft.amount = .exact(amount: 150_000)
				bills.editing?.extras?.draft.conditions.append(RuleCondition(field: .amountOutflow, op: .gt, value: .amount(amount: 100_000)))
				let editing = try #require(bills.editing)
				try #require(editing.warning(forExtraCondition: 0) == nil)
				let window = shown(BillEditor(model: bills, editing: editing))
				defer { window.close() }
				_ = try await Press.enabled("billEditor.save", in: window)
				let steps = workspace.stepCount
				// The name takes the keys as the dialog opens, which can come late.
				try await window.waitForTextFocus()
				await window.settle(0.5)
				try await window.focusField("1,500.00")
				let field = try #require(window.window.firstResponder as? NSTextView)
				try #require((field.delegate as? NSTextField)?.stringValue == "1,500.00")
				field.selectAll(nil)
				field.insertText("45.00", replacementRange: NSRange(location: NSNotFound, length: 0))
				clock.moveOn()
				try #require(window.keyDown(.return, at: clock.now))
				await window.settle(1)
				#expect(bills.editing != nil && workspace.stepCount == steps, "nobody has seen the warning yet")
				_ = try await Press.find("billEditor.extra.condition.0.warning", in: window)

				clock.moveOn()
				await clock.press(.return, in: window)
				#expect(await window.until(20) { workspace.stepCount == steps + 1 }, "\(bills.editing?.problem ?? "")")
			}
		}
	}

	private static func deposit(outOf envelope: String?) -> TransferQuestion {
		TransferQuestion(outsideAccountId: "brokerage", outsideName: "Brokerage", incoming: true, answer: nil, categoryId: nil, incomeOffered: true, leaves: envelope, borrowed: false)
	}

	@Test func whatADepositLeavesWhenTwoRowsAreJoined() async throws {
		try await withAllFeaturesBudget { workspace in
			try await PinnedClock.hold { clock in
				let accounts = AccountsModel(workspace: workspace)
				await accounts.load()
				let outside = try #require(accounts.offBudget.first)
				// Borrowed money isn't income, so a deposit from a loan leaves an income envelope.
				try #require(await workspace.perform(.setAccountType(accountId: outside.id, label: "personal_loan")), "\(String(describing: workspace.alert))")
				let month = try #require(await workspace.budgetMonth(J.october)), paycheck = try #require(month.groups.first { $0.isIncome }?.envelopes.first).id
				var ids: [String] = []
				for (account, amount) in [(outside.id, -5_000), (J.checking, 5_000)] as [(String, Int64)] {
					let id = UUID().uuidString.lowercased()
					try #require(await workspace.perform(.addTransaction(transaction: TransactionDraft(
						id: id, accountId: account, date: "2026-02-10", amount: amount, payeeId: nil, payeeName: "Corner Shop", categoryId: nil, notes: nil, cleared: false, splits: []
					))))
					ids.append(id)
				}
				let register = RegisterModel(workspace: workspace, scope: .all)
				await register.load()
				register.selection = Set(ids)
				await register.refreshMakeTransfer()
				#expect(await !register.makeTransfer())
				let linking = try #require(register.linking), purpose = linking.purpose
				let window = shown(LinkMoneySheet(model: linking))
				defer { window.close() }
				try #require(await window.until { purpose.isLoaded && purpose.question != nil })
				let asked = try #require(purpose.question)
				try #require(asked.leaves == nil)
				purpose.answer = .other
				await purpose.choose(Self.household)
				// The deposit is given an envelope while the dialog is open.
				try #require(await workspace.perform(.editTransaction(transactionId: ids[1], transaction: TransactionDraft(
					id: ids[1], accountId: J.checking, date: "2026-02-10", amount: 5_000, payeeId: nil, payeeName: "Corner Shop", categoryId: paycheck, notes: nil, cleared: false, splits: []
				))))
				try await returnNeverSavesUnread(
					.justAfter, in: window, of: workspace, clock: clock, save: "linkMoney.save", warning: "purpose.leaves", check: {}
				)
			}
		}
	}

	// MARK: Suggestions

	/// The question is asked between finding the button and pressing it, so it can't have been drawn.
	@Test func approveAnyway() async throws {
		try await withAllFeaturesBudget { workspace in
			try await PinnedClock.hold { clock in
				try #require(await workspace.change { try await $0.importProposal(text: try await ConfirmedItemTests.reply(for: workspace, expecting: "1.00"), source: .paste) } != nil)
				let model = ProposalsModel(workspace: workspace, pasteboard: SystemPasteboard())
				await model.load()
				let id = try #require(model.waiting.first?.suggestions.first { $0.card.changeId == "c0" }?.id)
				let window = TakeoverWindow(size: CGSize(width: 1000, height: 1400)) { MagicMoneyScreen(workspace: workspace, model: model) }
				defer { window.close() }
				try await returnNeverSavesUnread(
					.justAfter, in: window, of: workspace, clock: clock, save: "suggestion.approve.c0", warning: "suggestion.stale.c0",
					reset: { model.confirming.remove(id) }, check: {}, isClosed: { !model.waiting.flatMap(\.suggestions).contains { $0.id == id } },
					press: {
						guard let button = Press.element("suggestion.approve.c0", in: window.host), Press.isEnabled(button) else { return false }
						model.confirming.insert(id)
						_ = button.perform(NSSelectorFromString("accessibilityPerformPress"))
						return true
					}
				)
			}
		}
	}

	@Test func whatADepositLeaves() async throws {
		try await withAllFeaturesBudget { workspace in
			try await PinnedClock.hold { clock in
				let fix = PaymentFixModel(workspace: workspace, drill: .card(first: "2026-01-01", last: "2026-12-31", line: .unsorted(categoryId: Self.emergencyFund)))
				await fix.load()
				let first = fix.index
				let window = shown(PaymentFixSheet(model: fix, desk: CardDesk(workspace: workspace)))
				defer { window.close() }
				await window.settle(0.5)
				fix.purpose.answer = .other
				await fix.purpose.choose(Self.household)
				try await returnNeverSavesUnread(
					.justAfter, in: window, of: workspace, clock: clock, save: "paymentFix.save", warning: "purpose.leaves",
					type: { fix.purpose.ask(Self.deposit(outOf: "Paycheck")) }, check: {}, isClosed: { fix.index != first }
				)
			}
		}
	}
}
