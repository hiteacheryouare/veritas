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
			#expect(model.actionProblem == nil, "\(model.actionProblem?.message ?? "")")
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
			#expect(model.actionProblem == nil, "the page has nothing to explain")

			#expect(await !model.post(card, datedToday: true), "asked again later from a card that is behind, the core refuses it")
			#expect(model.actionProblem != nil)
			#expect(workspace.stepCount == steps + 1)
			#expect(try await total(workspace) == before - 1_100)
		}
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
			await window.press(.return)

			#expect(await window.until { toasts.current != nil })
			#expect(toasts.current?.message == "Marked Amber lamp paid")
			#expect(closes == 1)
			#expect(model.actionProblem == nil, "\(model.actionProblem?.message ?? "")")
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
			await window.press(.return)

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
