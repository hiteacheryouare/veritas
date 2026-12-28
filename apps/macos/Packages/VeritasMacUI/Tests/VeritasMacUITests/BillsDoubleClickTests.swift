import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// The buttons that write money, double-clicked with the mouse on the real core
/// (fixtures/synthetic/all-features). A post is one row, or one in each account of a move, and never the next item's.
@MainActor
@Suite(.serialized, .processGlobals)
struct BillsDoubleClickTests {
	typealias J = TakeoverJourneyTests

	private func total(_ workspace: WorkspaceModel) async throws -> Int64 {
		try #require(try await workspace.quietly { try await $0.accounts() }?.accounts.first { $0.id == J.checking }).total
	}

	/// Adds one through the editor's model, dated today.
	private func add(_ name: String, _ amount: Int64, _ filing: BillFiling = .scheduled, to model: BillsModel) async throws -> BillCard {
		let before = Set(model.bills.map(\.id))
		await model.startNew(filing)
		model.editing?.draft.name = name
		model.editing?.draft.accountId = J.checking
		model.editing?.draft.amount = .exact(amount: amount)
		try #require(await model.save(), "\(model.editing?.problem ?? "")")
		return try #require(model.cards.first { !before.contains($0.billId) })
	}

	@Test func doubleClickingPostTodayPostsThatRowOnceAndNeverTheNext() async throws {
		try await withAllFeaturesBudget { workspace in
			let model = BillsModel(workspace: workspace, page: .automations)
			await model.load()
			let first = try await add("Amber lamp", 1_100, to: model)
			let second = try await add("Brass hinge", 2_300, to: model)
			let toasts = ToastCenter.held()
			let window = TakeoverWindow(size: CGSize(width: 1000, height: 1400)) { AutomationsScreen(workspace: workspace, model: model).environment(toasts) }
			defer { window.close() }
			let (before, steps) = (try await total(workspace), workspace.stepCount)
			let point = try await window.middle(of: "scheduled.\(first.billId).postNow")
			let below = try await window.middle(of: "scheduled.\(second.billId).postNow")

			window.click(point, count: 1)
			window.click(point, count: 2)
			#expect(await window.until { toasts.current != nil }, "the toast offers Undo")
			#expect(toasts.current?.message == "Posted Amber lamp")
			#expect(model.problem(for: first.billId) == nil && model.problem(for: second.billId) == nil)
			#expect(workspace.stepCount == steps + 1)
			#expect(try await total(workspace) == before - 1_100)

			try #require(await window.until { model.card(first.billId) == nil })
			await window.settle(0.5)
			let risen = try await window.middle(of: "scheduled.\(second.billId).postNow")
			#expect(risen.y < below.y, "the next row slid up")
			window.click(risen, count: 2)
			await window.settle(0.5)
			#expect(workspace.stepCount == steps + 1, "a double-click's second click never posts the row that slid under it")

			window.click(risen, count: 1)
			#expect(await window.until { toasts.current?.message == "Posted Brass hinge" }, "and a click of its own does")
			#expect(workspace.stepCount == steps + 2)
			#expect(try await total(workspace) == before - 1_100 - 2_300)
			await toasts.undoCurrent()
			#expect(try await total(workspace) == before - 1_100, "Undo takes back that one")
		}
	}

	@Test func aSecondPostWhileTheFirstIsSavedIsDropped() async throws {
		try await withAllFeaturesBudget { workspace in
			let model = BillsModel(workspace: workspace, page: .automations)
			await model.load()
			let card = try await add("Amber lamp", 1_100, to: model)
			let (before, steps) = (try await total(workspace), workspace.stepCount)

			async let one = model.post(card, datedToday: true)
			async let two = model.post(card, datedToday: true)
			#expect(await [one, two].filter(\.self).count == 1)
			#expect(model.problem(for: card.billId) == nil, "the page has nothing to explain")

			#expect(await !model.post(card, datedToday: true), "asked again later from a card that is behind, the core refuses it")
			#expect(model.problem(for: card.billId) != nil)
			#expect(workspace.stepCount == steps + 1)
			#expect(try await total(workspace) == before - 1_100)
		}
	}

	/// One item saving never swallows a press on another, and each toast's Undo is its own.
	@Test func aPostOnAnotherRowWhileTheFirstIsSavingIsKept() async throws {
		try await withAllFeaturesBudget { workspace in
			let model = BillsModel(workspace: workspace, page: .automations)
			await model.load()
			let first = try await add("Amber lamp", 1_100, to: model)
			let second = try await add("Brass hinge", 2_300, to: model)
			let (before, steps) = (try await total(workspace), workspace.stepCount)
			var (firstStep, secondStep) = (0, 0)

			async let one = model.post(first, datedToday: true) { firstStep = $0 }
			async let two = model.post(second, datedToday: true) { secondStep = $0 }
			#expect(await [one, two] == [true, true])

			#expect(Set([firstStep, secondStep]) == [steps + 1, steps + 2])
			#expect(try await total(workspace) == before - 1_100 - 2_300)
			#expect(model.card(first.billId) == nil && model.card(second.billId) == nil, "the page shows both")
		}
	}

	@Test func aConfirmedDeleteWaitsForWhatTheItemIsDoing() async throws {
		try await withAllFeaturesBudget { workspace in
			let model = BillsModel(workspace: workspace, page: .automations)
			await model.load()
			let card = try await add("Amber lamp", 1_100, to: model)
			let (before, steps) = (try await total(workspace), workspace.stepCount)

			var deletes: [Task<Bool, Never>] = []
			let posted = await model.post(card, datedToday: true) { _ in
				deletes = (0..<2).map { _ in Task { await model.delete(card.billId) } }
			}
			#expect(posted)
			var deleted = 0
			for delete in deletes where await delete.value { deleted += 1 }
			#expect(deleted == 1, "confirmed twice while the post was finishing, deleted once")

			#expect(model.bill(card.billId) == nil)
			#expect(workspace.alert == nil)
			#expect(workspace.stepCount == steps + 2)
			#expect(try await total(workspace) == before - 1_100, "what it posted stays")
		}
	}

	/// The page behind an open Mark Paid moves on to the next date, which puts the card in another section.
	@Test func markPaidLeftOpenOnThePageNeverPaysALaterDate() async throws {
		try await withAllFeaturesBudget { workspace in
			let model = BillsModel(workspace: workspace)
			await model.load()
			let opened = try await add("Amber lamp", 1_100, .bill, to: model)
			let pay = "bill.\(opened.billId).pay"
			let window = TakeoverWindow(size: CGSize(width: 1000, height: 1400)) { BillsScreen(workspace: workspace, model: model, paying: opened) }
			defer { window.close() }
			#expect(await window.until { inPopover("\(pay).confirm", of: window) != nil }, "it opened")

			#expect(await workspace.perform(.payBill(payment: BillPayment(billId: opened.billId, occurrence: opened.date, showed: nil, amount: -1_100, date: model.today, rest: .stillDue, lines: nil, sides: [], budgetPrincipal: false))))
			let (before, steps) = (try await total(workspace), workspace.stepCount)
			#expect(await window.until { model.problem(for: opened.billId) == BillWords.dateMovedOn(opened.date) }, "the card says the date moved on")
			#expect(model.card(opened.billId).map { $0.date > opened.date } == true)
			_ = try await ConfirmButtonPressTests.find("bill.\(opened.billId).problem", in: window)

			if let confirm = inPopover("\(pay).confirm", of: window) { Self.press(confirm) }
			await window.settle(1)
			#expect(workspace.stepCount == steps)
			#expect(try await total(workspace) == before, "one payment, for the date it was opened for")
		}
	}

	@Test func markPaidOnThePagePaysItsDateAndLeavesNothingToExplain() async throws {
		try await withAllFeaturesBudget { workspace in
			let model = BillsModel(workspace: workspace)
			await model.load()
			let opened = try await add("Amber lamp", 1_100, .bill, to: model)
			let toasts = ToastCenter.held()
			let window = TakeoverWindow(size: CGSize(width: 1000, height: 1400)) { BillsScreen(workspace: workspace, model: model, paying: opened).environment(toasts) }
			defer { window.close() }
			let confirm = "bill.\(opened.billId).pay.confirm"
			#expect(await window.until { inPopover(confirm, of: window) != nil }, "it opened")
			let (before, steps) = (try await total(workspace), workspace.stepCount)

			Self.press(try #require(inPopover(confirm, of: window)))
			#expect(await window.until { toasts.current?.message == "Marked Amber lamp paid" })
			#expect(await window.until { inPopover(confirm, of: window) == nil }, "it closed")
			await window.settle(1)
			#expect(model.problem(for: opened.billId) == nil)
			#expect(workspace.stepCount == steps + 1)
			#expect(try await total(workspace) == before - 1_100)
		}
	}

	private static func press(_ button: NSObject) {
		_ = button.perform(NSSelectorFromString("accessibilityPerformPress"))
	}

	/// Pressed before the page has caught up, so the core refuses it, and pressed again after.
	@Test func markPaidRefusedForItsDateNeverPaysTheNextOne() async throws {
		try await withAllFeaturesBudget { workspace in
			let model = BillsModel(workspace: workspace)
			await model.load()
			let opened = try await add("Amber lamp", 1_100, .bill, to: model)
			let pay = "bill.\(opened.billId).pay"
			let window = TakeoverWindow { LiveCard(id: opened.billId, model: model) }
			defer { window.close() }
			let point = try await window.middle(of: "\(pay).confirm")
			#expect(await workspace.perform(.payBill(payment: BillPayment(billId: opened.billId, occurrence: opened.date, showed: nil, amount: -1_100, date: model.today, rest: .stillDue, lines: nil, sides: [], budgetPrincipal: false))))
			let (before, steps) = (try await total(workspace), workspace.stepCount)
			#expect(model.card(opened.billId)?.date == opened.date, "the page is behind")

			window.click(point)
			_ = try await ConfirmButtonPressTests.find("\(pay).problem", in: window)
			#expect(await window.until { model.card(opened.billId)?.date != opened.date })
			window.click(try await window.middle(of: "\(pay).confirm"))
			await window.pressNow(.return)
			await window.settle(1)

			#expect(workspace.stepCount == steps)
			#expect(try await total(workspace) == before, "one payment, for the date it was opened for")
		}
	}

	private struct LiveCard: View {
		let id: String
		let model: BillsModel

		var body: some View {
			if let card = model.card(id) { BillPayPopover(card: card, model: model) {} }
		}
	}

	private func inPopover(_ identifier: String, of window: TakeoverWindow) -> NSObject? {
		let assistive = NSSelectorFromString("accessibilitySetValue:forAttribute:")
		(NSApplication.shared as NSObject).perform(assistive, with: true as NSNumber, with: "AXEnhancedUserInterface")
		defer { (NSApplication.shared as NSObject).perform(assistive, with: false as NSNumber, with: "AXEnhancedUserInterface") }
		let popovers = NSApp.windows.filter { $0.isVisible && $0.parent === window.window }
		return popovers.lazy.compactMap { popover in
			_ = popover.accessibilityHitTest(CGPoint(x: popover.frame.midX, y: popover.frame.midY))
			return popover.contentView.flatMap { ConfirmButtonPressTests.element(identifier, in: $0) }
		}.first
	}

	@Test func doubleClickingMarkPaidPaysOnceAndOffersUndo() async throws {
		try await withAllFeaturesBudget { workspace in
			let model = BillsModel(workspace: workspace)
			await model.load()
			let card = try await add("Amber lamp", 1_100, .bill, to: model)
			let toasts = ToastCenter.held()
			var closes = 0
			let window = TakeoverWindow { BillPayPopover(card: card, model: model) { closes += 1 }.environment(toasts) }
			defer { window.close() }
			let (before, steps) = (try await total(workspace), workspace.stepCount)
			let point = try await window.middle(of: "bill.\(card.billId).pay.confirm")

			window.click(point, count: 1)
			window.click(point, count: 2)
			await window.pressNow(.return)

			#expect(await window.until { toasts.current != nil })
			#expect(toasts.current?.message == "Marked Amber lamp paid")
			#expect(closes == 1)
			#expect(model.problem(for: card.billId) == nil)
			#expect(workspace.stepCount == steps + 1)
			#expect(try await total(workspace) == before - 1_100)
			await toasts.undoCurrent()
			#expect(try await total(workspace) == before)
		}
	}

	@Test func doubleClickingCreateMakesOneBill() async throws {
		try await withAllFeaturesBudget { workspace in
			let model = BillsModel(workspace: workspace)
			await model.load()
			let before = model.bills.count
			let window = TakeoverWindow { Color.clear.modifier(BillDialogs(model: model)) }
			defer { window.close() }
			await model.startNew(.bill)
			model.editing?.draft.accountId = J.checking
			model.editing?.draft.amount = .exact(amount: 1_100)
			try #require(await window.until { window.center.isActive })
			await window.settle(0.5)
			let steps = workspace.stepCount
			let point = try await window.middle(of: "billEditor.save")

			window.click(point, count: 1)
			window.click(point, count: 2)
			await window.pressNow(.return)

			#expect(await window.until { !window.center.isActive }, "the editor closes and stays closed")
			await window.settle(1)
			#expect(!window.center.isActive)
			await model.load()
			#expect(model.bills.count == before + 1)
			#expect(workspace.stepCount == steps + 1)
		}
	}

	/// A bill's File As, refused by the core, is explained on every place that offers it.
	@Test func aRefusedFileAsIsShownOnStoppedAndPaidCards() async throws {
		try await withAllFeaturesBudget { workspace in
			let model = BillsModel(workspace: workspace)
			await model.load()
			let card = try await add("Amber lamp", 1_100, .bill, to: model)
			#expect(await model.end(card.billId))
			let ended = try #require(model.bill(card.billId))
			#expect(await !model.file(card.billId, as: .paycheck), "money out is never a paycheck")
			let refusal = try #require(model.problem(for: card.billId))
			let paid = PaidBillCard(
				billId: card.billId, name: card.name, payeeName: nil, icon: nil, flow: .out, filing: .bill, amount: 1_100, count: 1, lastDate: model.today, state: .ended, nextDate: nil
			)
			let window = TakeoverWindow {
				VStack {
					StoppedBillCard(bill: ended, model: model)
					PaidCardView(card: paid, model: model)
				}
			}
			defer { window.close() }
			for place in ["bill", "paid"] {
				let note = try await ConfirmButtonPressTests.find("\(place).\(card.billId).problem", in: window)
				#expect((ConfirmButtonPressTests.attribute("AXTitle", of: note) as? String)?.contains(refusal) != false)
			}
			model.forgetProblem(for: card.billId)
			#expect(model.filingProblem(for: card.billId) == nil)
		}
	}

	/// BL-6 rule 11: the daily run skips a transfer to a closed account, so its card says why and never that it posts itself.
	@Test func aTransferThatPostsItselfSaysWhyItStoppedOnceItsOtherAccountIsClosed() async throws {
		try await withAllFeaturesBudget { workspace in
			let model = BillsModel(workspace: workspace)
			await model.load()
			let before = Set(model.bills.map(\.id))
			let other = try #require(model.names.payees.first { $0.transferAccountId != nil && $0.transferAccountId != J.checking && !$0.name.isEmpty })
			let otherAccount = try #require(other.transferAccountId)
			await model.startNew(.bill)
			model.editing?.draft.name = "Amber lamp"
			model.editing?.draft.accountId = J.checking
			model.editing?.draft.payeeId = other.id
			model.editing?.draft.amount = .exact(amount: 1_100)
			model.editing?.draft.autoPost = true
			model.editing?.firstDate = "2099-01-15"
			try #require(await model.save(), "\(model.editing?.problem ?? "")")
			let id = try #require(model.bills.first { !before.contains($0.id) }?.id)
			#expect(model.card(id)?.autoPost == true && model.cardProblem(for: id) == nil)

			#expect(await workspace.perform(.closeAccount(accountId: otherAccount, transferToAccountId: J.checking, categoryId: nil)))
			await model.load()
			#expect(model.bill(id)?.accountProblem == .otherClosed)
			let card = try #require(model.card(id))
			#expect(!card.autoPost)
			#expect(model.problem(for: id) == nil, "nobody pressed anything")
			let window = TakeoverWindow { BillCardView(card: card, model: model, showsDetails: false, isSelected: false, paying: .constant(nil)) }
			defer { window.close() }
			_ = try await ConfirmButtonPressTests.find("bill.\(id).problem", in: window)
		}
	}

	@Test func anItemWhoseRuleCannotBeReadOffersNoResume() {
		func bill(_ reason: BillReadOnlyReason?) -> BillSummary {
			BillSummary(
				id: "old", name: "Old", payeeId: nil, payeeName: nil, accountId: nil, accountName: nil, categoryId: nil, scheduledAmount: nil, isIncome: false, flow: .out,
				autoPost: false, nextDate: nil, state: .paused, status: .completed, draft: nil, customRule: false, readOnlyReason: reason, filing: .bill, allowedFilings: [.bill]
			)
		}
		#expect(bill(nil).canResume)
		#expect(!bill(.unreadableRule).canResume && !bill(.missingRule).canResume)
	}
}
