import AppKit
import SwiftUI
import Testing
import VeritasCore
@testable import VeritasDesign
@testable import VeritasKit
@testable import VeritasMacUI

/// Return, Esc and Tab pressed in an amount field do what they do in the rest of the dialog: Return saves, Esc leaves, and
/// Tab only moves on. The key goes to the field first, as it does in the app.
@MainActor
@Suite(.serialized, .processGlobals)
struct AmountFieldKeysTests {
	private typealias Press = ConfirmButtonPressTests
	private typealias J = TakeoverJourneyTests
	private static let day = "2026-11-15"

	/// One form, opened again for each key. A popover's content is shown by itself.
	private struct Form {
		let workspace: WorkspaceModel
		var size: TakeoverSize? = .medium
		/// What the field holds, for one that isn't the first.
		var holds: String?
		/// Typed over what's there. Without it the field is left as it opened.
		var typed: String?
		var before: (TakeoverWindow) async throws -> Void = { _ in }
		var isClosed: (() -> Bool)?
		/// For a Save that has to show a list of changes instead of writing.
		var asksFirst: (() -> Bool)?
		let view: AnyView
	}

	@MainActor
	private final class Closed {
		var isClosed = false
		func close() { isClosed = true }
	}

	private func isTyping(_ window: TakeoverWindow, _ holds: String?) -> Bool {
		guard let field = (window.window.firstResponder as? NSTextView)?.delegate as? FocusingTextField else { return false }
		return holds == nil || field.stringValue == holds
	}

	private func takeKeys(_ form: Form, in window: TakeoverWindow) async throws {
		let isField = { (field: NSTextField) in field is FocusingTextField && (form.holds == nil || field.stringValue == form.holds) }
		try #require(await window.until { TakeoverWindow.textField(in: window.host, where: isField) != nil }, "an amount field")
		// The dialog's own first field can take the keys late.
		let hasKeys = await window.until {
			if !isTyping(window, form.holds), let field = TakeoverWindow.textField(in: window.host, where: isField) { window.window.makeFirstResponder(field) }
			return isTyping(window, form.holds)
		}
		try #require(hasKeys, "the amount field has the keys")
	}

	/// The control with the keys, and where it is. A focused SwiftUI button isn't a view of its own, so accessibility says where it is.
	private func focused(in window: TakeoverWindow) -> (what: String, frame: CGRect?) {
		let responder = window.window.firstResponder
		if let field = (responder as? NSTextView)?.delegate as? NSTextField { return ("the field \"\(field.stringValue)\"", frame(of: field, in: window)) }
		if let view = responder as? NSView, view !== window.host, !(view is NSTextView) { return ("\(type(of: view))", frame(of: view, in: window)) }
		guard let element = window.host.accessibilityFocusedUIElement as? any NSAccessibilityElementProtocol, element !== window.host else { return ("\(String(describing: responder))", nil) }
		let onScreen = window.window.convertFromScreen(element.accessibilityFrame())
		return ("\(Press.attribute("AXIdentifier", of: element) ?? element)", window.host.convert(onScreen, from: nil))
	}

	private func frame(of view: NSView, in window: TakeoverWindow) -> CGRect { view.convert(view.bounds, to: window.host) }

	private func isBefore(_ one: CGRect, _ other: CGRect, in window: TakeoverWindow) -> Bool {
		if abs(one.midY - other.midY) < 8 { return one.midX < other.midX }
		return window.host.isFlipped ? one.midY < other.midY : one.midY > other.midY
	}

	/// The text fields Tab went past on its way from one control to the other. From the last one it goes round to the first.
	private func passed(from start: CGRect, to end: CGRect, isBack: Bool, in window: TakeoverWindow) -> [String] {
		let (first, last) = isBack ? (end, start) : (start, end)
		let isRound = !isBefore(first, last, in: window)
		return TakeoverWindow.views(in: window.host, of: NSTextField.self).filter { $0.isEditable && $0.isEnabled }.filter {
			let place = frame(of: $0, in: window)
			guard !place.insetBy(dx: -1, dy: -1).contains(start), !place.insetBy(dx: -1, dy: -1).contains(end) else { return false }
			let isAfter = isBefore(first, place, in: window), isAhead = isBefore(place, last, in: window)
			return isRound ? isAfter || isAhead : isAfter && isAhead
		}.map(\.stringValue)
	}

	private func keysWork(in name: String, _ open: () async throws -> Form) async throws {
		for key in [TakeoverWindow.Key.tab, .backtab, .escape, .return] {
			try await PinnedClock.hold { clock in
				let form = try await open()
				let window = TakeoverWindow {
					if let size = form.size { PresentedOnce(size: size) { form.view } } else { form.view }
				}
				defer { window.close() }
				await window.settle(0.6)
				try await form.before(window)
				try await takeKeys(form, in: window)
				if let typed = form.typed { try await window.selectAllAndType(typed) }
				await window.settle(0.6)
				let isClosed = form.isClosed ?? { window.center.entries.isEmpty }
				let steps = form.workspace.stepCount
				let field = (window.window.firstResponder as? NSTextView)?.delegate as? NSTextField, text = field?.stringValue
				try #require(isTyping(window, nil) && !isClosed())
				clock.moveOn()

				await window.pressInField(key, at: clock.now)

				switch key {
				case .return:
					if let asks = form.asksFirst {
						#expect(await window.until(20, asks), "Return in \(name) shows what would change")
						#expect(!isClosed() && form.workspace.stepCount == steps, "Return in \(name) saves nothing before that's read")
					} else {
						#expect(await window.until(20) { isClosed() && form.workspace.stepCount == steps + 1 }, "Return in \(name) saves")
					}
				case .escape:
					#expect(await window.until(20, isClosed), "Esc in \(name) closes it")
					#expect(form.workspace.stepCount == steps, "Esc in \(name) saves nothing")
				default:
					await window.settle(0.6)
					#expect(!isClosed() && form.asksFirst?() != true && form.workspace.stepCount == steps, "\(key) in \(name) saves nothing")
					#expect(window.window.firstResponder !== window.window, "\(key) in \(name) leaves the keys in the form")
					#expect(TakeoverWindow.textField(in: window.host) { $0 is FocusingTextField && $0.stringValue == text } != nil, "\(key) in \(name) keeps what was typed")
					let landed = focused(in: window)
					if let field, let end = landed.frame {
						let skipped = passed(from: frame(of: field, in: window), to: end, isBack: key == .backtab, in: window)
						#expect(skipped.isEmpty, "\(key) in \(name) went to \(landed.what) past \(skipped)")
					}
				}
			}
		}
	}

	// MARK: Sheets

	@Test func moveMoney() async throws {
		try await InterestScreens.on {
			try await keysWork(in: "Move Money") {
				let (workspace, pay) = try await InterestScreens.moveCountedTwice()
				pay.interestCategoryID = "interest"
				pay.interest.type("0")
				await pay.refreshPreview()
				try #require(pay.canSave && pay.countedTwice == nil)
				return Form(workspace: workspace, typed: "120.00", view: AnyView(MoveMoneySheet(model: pay)))
			}
		}
	}

	@Test func aTransaction() async throws {
		try await InterestScreens.on {
			try await keysWork(in: "a transaction") {
				let workspace = try await InterestScreens.workspace(.plain)
				let editor = TransactionEditorModel(workspace: workspace, accountID: "carloan")
				await editor.load()
				editor.typePayee("Lakeshore")
				editor.typeAmount("42.00")
				await editor.refreshCounted()
				return Form(workspace: workspace, typed: "43.00", view: AnyView(TransactionSheet(model: editor)))
			}
		}
	}

	@Test func aCardPurchase() async throws {
		try await withAllFeaturesBudget { workspace in
			let card = try await SaveAsksForWhatIsThereTests.giftCard(in: workspace)
			try await keysWork(in: "a card purchase") {
				let model = CardMoneyModel(workspace: workspace, card: card, action: .spend)
				await model.load()
				return Form(workspace: workspace, size: .small, typed: "3.00", view: AnyView(CardMoneySheet(model: model)))
			}
		}
	}

	@Test func markPaidWithItsLines() async throws {
		try await InterestScreens.on {
			try await keysWork(in: "Mark Paid") {
				let (bills, pay) = try await InterestScreens.billCountedTwice()
				try #require(pay.lines.first { $0.value.part == .interest }?.field).type("0")
				await pay.refresh()
				try #require(pay.canSave && pay.countedTwice.isEmpty)
				return Form(workspace: bills.workspace, view: AnyView(BillPaySheet(pay: pay, model: bills)))
			}
		}
	}

	@Test(arguments: ["its payment", "its unpaid interest"]) func loanDetails(_ field: String) async throws {
		try await InterestScreens.on {
			try await keysWork(in: "Loan details, \(field)") {
				let workspace = try await InterestScreens.workspace(.plain)
				let model = LoanDetailsModel(workspace: workspace, accountID: "carloan", accountName: "Car loan")
				await model.load()
				let isUnpaid = field == "its unpaid interest"
				if isUnpaid {
					model.unpaid.type("56.49")
					await model.settleUnpaid()
					try #require(model.unpaidLower == nil)
				}
				return Form(
					workspace: workspace, size: .small, holds: isUnpaid ? "56.49" : nil, typed: isUnpaid ? nil : "215.00",
					before: { if isUnpaid { try await Press.press("loan.more", in: $0) } }, view: AnyView(LoanDetailsSheet(model: model) {})
				)
			}
		}
	}

	/// A new payment day leaves out interest already added, so Return shows that instead of saving.
	@Test func loanDetailsThatChangeInterestAlreadyAdded() async throws {
		try await InterestScreens.on {
			try await keysWork(in: "Loan details with a new payment day") {
				let workspace = try await InterestScreens.workspace(.plain)
				let model = LoanDetailsModel(workspace: workspace, accountID: "carloan", accountName: "Car loan")
				await model.load()
				model.paymentDay = model.paymentDay == 5 ? 6 : 5
				await model.refreshPreview()
				try #require(model.hasChanges)
				return Form(workspace: workspace, size: .small, typed: "215.00", asksFirst: { model.review != nil }, view: AnyView(LoanDetailsSheet(model: model) {}))
			}
		}
	}

	@Test func aNewAccount() async throws {
		try await InterestScreens.on {
			let workspace = try await InterestScreens.workspace(.plain)
			let accounts = AccountsModel(workspace: workspace)
			await accounts.load()
			try await keysWork(in: "New Account") {
				Form(
					workspace: workspace, size: .small, typed: "250.00",
					before: {
						try await $0.waitForTextFocus()
						try await $0.type("Rainy day")
					},
					view: AnyView(NewAccountSheet(model: accounts))
				)
			}
		}
	}

	// MARK: Where Tab used to save

	@Test func aGoalsNewTarget() async throws {
		try await AppClock.$override.withValue(AppClock(day: Self.day)) {
			let workspace = try await InterestScreens.workspace(.plain)
			let goals = GoalsScreenModel(workspace: workspace)
			await goals.load()
			let laptop = try #require(goals.open.first { $0.id == "laptop" })
			try await keysWork(in: "Change Target") {
				Form(workspace: workspace, size: .small, typed: "1,600.00", view: AnyView(RetargetGoalSheet(goals: goals, goal: laptop)))
			}
		}
	}

	@Test func moveBudget() async throws {
		try await withAllFeaturesBudget { workspace in
			let screen = BudgetScreenModel(workspace: workspace, month: J.october)
			await screen.load()
			try await keysWork(in: "Move Budget") {
				Form(workspace: workspace, size: .small, typed: "12.50", view: AnyView(MoveBudgetSheet(screen: screen, from: J.groceries)))
			}
		}
	}

	@Test func holdForNextMonth() async throws {
		try await AppClock.$override.withValue(AppClock(day: Self.day)) {
			let workspace = try await InterestScreens.workspace(.plain)
			let screen = BudgetScreenModel(workspace: workspace, month: StubBudget.month)
			await screen.load()
			try await keysWork(in: "Hold for Next Month") {
				let closed = Closed()
				return Form(workspace: workspace, size: nil, typed: "30.00", isClosed: { closed.isClosed }, view: AnyView(HoldPopover(screen: screen, toBudget: 5_000, close: closed.close)))
			}
		}
	}

	@Test func theInterestSomeoneKnows() async throws {
		try await InterestScreens.on {
			try await keysWork(in: "the interest amount") {
				let workspace = try await InterestScreens.workspace(.waiting)
				let page = await InterestScreens.page(workspace, "savings"), entry = try #require(page.waiting.first), closed = Closed()
				return Form(
					workspace: workspace, size: nil, typed: "31.40", isClosed: { closed.isClosed },
					view: AnyView(InterestAmountPopover(entry: entry, answers: page.answers, close: closed.close) { _ in closed.close() })
				)
			}
		}
	}

	private func bill(in model: BillsModel) async throws -> BillCard {
		let before = Set(model.bills.map(\.id))
		await model.startNew(.bill)
		model.editing?.draft.name = "Amber lamp"
		model.editing?.own = .account(accountId: J.checking)
		model.editing?.draft.amount = .exact(amount: 1_100)
		try #require(await model.save(), "\(model.editing?.problem ?? "")")
		return try #require(model.cards.first { !before.contains($0.billId) })
	}

	@Test func markPaidAndABillsOwnAmount() async throws {
		try await withAllFeaturesBudget { workspace in
			let model = BillsModel(workspace: workspace)
			await model.load()
			let card = try await bill(in: model)
			try await keysWork(in: "a bill's amount") {
				let amending = BillsModel.Amending(source: "test", billId: card.billId, name: "Amber lamp", date: card.date, amount: 1_100)
				model.amending = amending
				return Form(workspace: workspace, size: nil, typed: "12.50", isClosed: { model.amending == nil }, view: AnyView(BillAmountPopover(amending: amending, model: model)))
			}
			try await keysWork(in: "Mark Paid's popover") {
				let closed = Closed(), card = try #require(model.card(card.billId))
				return Form(workspace: workspace, size: nil, isClosed: { closed.isClosed }, view: AnyView(BillPayPopover(card: card, model: model, close: closed.close)))
			}
		}
	}

	/// An amount nobody can read stays where it is, with the reason under it.
	@Test func markPaidsPopoverStaysOpenAndSaysWhy() async throws {
		try await withAllFeaturesBudget { workspace in
			try await PinnedClock.hold { clock in
				let model = BillsModel(workspace: workspace)
				await model.load()
				let card = try await bill(in: model), closed = Closed()
				let form = Form(workspace: workspace, size: nil, isClosed: { closed.isClosed }, view: AnyView(BillPayPopover(card: card, model: model, close: closed.close)))
				let window = TakeoverWindow { form.view }
				defer { window.close() }
				await window.settle(0.6)
				try await takeKeys(form, in: window)
				try await window.selectAllAndType("11+")
				let steps = workspace.stepCount
				clock.moveOn()
				await window.pressInField(.return, at: clock.now)

				let problem = try await Press.find("bill.\(card.billId).pay.problem", in: window)
				#expect(Press.spoken(in: problem).joined().contains("11+"))
				#expect(!closed.isClosed && workspace.stepCount == steps)

				try await takeKeys(form, in: window)
				try await window.selectAllAndType("11.00")
				clock.moveOn()
				await window.pressInField(.return, at: clock.now)
				#expect(await window.until(20) { closed.isClosed && workspace.stepCount == steps + 1 }, "it pays once the amount reads")
			}
		}
	}
}
