import AppKit
import SwiftUI
import Testing
import VeritasCore
@testable import VeritasDesign
import VeritasKit
import VeritasTestSupport
@testable import VeritasMacUI

/// A page that holds the keys lets them pass while a dialog covers it: Return goes to the dialog's
/// default button, not to the page. Once the dialog closes the arrows move on from where they were.
/// The dialog opens the way a menu command opens one, with the page still holding the keys.
@MainActor
@Suite(.serialized, .processGlobals)
struct PageKeysUnderDialogTests {
	@Test func budget() async throws {
		try await AppClock.$override.withValue(AppClock(day: "2026-11-15")) {
			let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), preferences: InMemoryDefaults())
			await workspace.reopen(document: StubLaunch.budgetDocument)
			workspace.chooseMonthCount(1)
			let screen = BudgetScreenModel(workspace: workspace, month: StubBudget.month)
			await screen.load()
			let dialog = TestDialog()
			let window = TakeoverWindow(size: CGSize(width: 1200, height: 900)) { BudgetScreen(workspace: workspace, screen: screen).under(dialog) }
			defer { window.close() }
			await window.settle(0.5)

			await window.pressNow(.down)
			let place = try #require(screen.selection, "the arrows reach the page")
			try await returnGoesToTheDialog(dialog, in: window)
			#expect(screen.editing == nil, "the envelope behind the dialog didn't start editing")

			await window.pressNow(.down)
			#expect(screen.selection != nil && screen.selection != place, "the arrows move on from the same envelope")
		}
	}

	@Test func bills() async throws {
		try await withAllFeaturesBudget { workspace in
			let model = BillsModel(workspace: workspace)
			let dialog = TestDialog()
			let window = TakeoverWindow(size: CGSize(width: 1200, height: 1000)) { BillsScreen(workspace: workspace, model: model).under(dialog) }
			defer { window.close() }
			try #require(await window.until(20) { model.hasLoaded })
			await window.settle(0.5)
			try #require(model.cards.count > 1)

			await window.pressNow(.down)
			await window.pressNow(.return)
			try #require(await window.until(10) { model.editing != nil }, "Return on the page opens the bill")
			let place = model.editing?.id
			model.cancelEditing()
			try #require(await window.until(10) { !window.center.isActive })
			await window.settle(0.5)

			try await returnGoesToTheDialog(dialog, in: window)
			#expect(model.editing == nil, "the bill behind the dialog didn't open")

			await window.pressNow(.down)
			await window.pressNow(.return)
			#expect(await window.until(10) { model.editing != nil }, "the keys still reach the page")
			#expect(model.editing?.id != place, "the arrows move on from the same bill")
			model.cancelEditing()
		}
	}

	@Test func billCalendar() async throws {
		try await withAllFeaturesBudget { workspace in
			let model = BillsModel(workspace: workspace)
			let calendar = BillCalendarModel(workspace: workspace)
			let dialog = TestDialog()
			let window = TakeoverWindow(size: CGSize(width: 1200, height: 1000)) {
				BillsScreen(workspace: workspace, model: model, calendar: calendar, showsCalendar: true).under(dialog)
			}
			defer { window.close() }
			try #require(await window.until(20) { calendar.hasLoaded })
			await window.settle(0.8)

			let start = calendar.selected
			await window.pressNow(.right)
			try #require(await window.until(5) { calendar.selected != start }, "the arrows reach the calendar")
			let place = calendar.selected

			try await returnGoesToTheDialog(dialog, in: window)

			await window.pressNow(.right)
			#expect(await window.until(5) { calendar.selected > place }, "the arrows move on from the same day")
		}
	}

	@Test func wallet() async throws {
		try await withAllFeaturesBudget { workspace in
			try await Self.addGiftCards(to: workspace)
			let wallet = WalletModel(workspace: workspace)
			let dialog = TestDialog()
			let window = TakeoverWindow(size: CGSize(width: 1200, height: 1000)) { WalletScreen(workspace: workspace, wallet: wallet).under(dialog) }
			defer { window.close() }
			try #require(await window.until(20) { wallet.page != nil })
			await window.settle(0.8)

			await window.pressNow(.right)
			let place = try #require(wallet.selection, "the arrows reach the Wallet")
			try await returnGoesToTheDialog(dialog, in: window)

			await window.pressNow(.right)
			#expect(wallet.selection != nil && wallet.selection != place, "the arrows move on from the same card")
		}
	}

	@Test func magicMoney() async throws {
		try await withAllFeaturesBudget { workspace in
			try #require(await workspace.change { try await $0.importProposal(text: try await ConfirmedItemTests.reply(for: workspace), source: .paste) } != nil)
			let dialog = TestDialog()
			let window = TakeoverWindow(size: CGSize(width: 1000, height: 1400)) { MagicMoneyScreen(workspace: workspace).under(dialog) }
			defer { window.close() }
			_ = try await ConfirmButtonPressTests.find("suggestion.card.c0", in: window)
			await window.settle(0.5)

			await window.pressNow(.down)
			try #require(await window.until(5) { Self.isSelected("suggestion.card.c0", in: window) }, "the arrows reach the page")
			try await returnGoesToTheDialog(dialog, in: window)

			await window.pressNow(.down)
			#expect(await window.until(5) { Self.isSelected("suggestion.card.c1", in: window) }, "the arrows move on from the same suggestion")
			#expect(!Self.isSelected("suggestion.card.c0", in: window))
		}
	}

	@Test func aCardHeldWithSpaceLetsGoWhenADialogCoversIt() async throws {
		let lamp = CardLamp()
		let dialog = TestDialog()
		let window = TakeoverWindow { LampCard(art: .design(id: "coffee", colorway: 0), lamp: lamp, changeDesign: nil).under(dialog) }
		defer { window.close() }
		await window.settle(0.5)

		lamp.press(at: nil)
		try #require(lamp.isDrawn, "Space lights the card")
		dialog.isShown = true
		try #require(await window.until(10) { window.center.isActive }, "the dialog is up")
		#expect(await window.until(5) { !lamp.isDrawn }, "the card let go when the dialog took Space's key-up from it")
	}

	static func addGiftCards(to workspace: WorkspaceModel) async throws {
		for name in ["Plum Bakery", "Cedar Books"] {
			let today = WorkspaceModel.today()
			let card = NewCard.storedValue(kind: .gift, name: name, load: CardLoad(amount: 2_500, date: today, source: .alreadyHad, payee: nil, notes: nil), envelope: .giftCards, followsPurchases: true)
			let add = WalletCommand.addCard(cardId: UUID().uuidString.lowercased(), look: CardLook(design: "coffee", colorway: 0, picture: nil), expiry: nil, card: card)
			try #require(await workspace.perform(.wallet(command: add, today: today)))
		}
	}

	private func returnGoesToTheDialog(_ dialog: TestDialog, in window: TakeoverWindow) async throws {
		dialog.isShown = true
		try #require(await window.until(10) { window.center.isActive }, "the dialog is up")
		await window.settle(1)
		await window.pressHeld(.return)
		#expect(await window.until(10) { dialog.confirmed == 1 }, "the dialog's default button took Return")
		#expect(await window.until(10) { !window.center.isActive }, "and the dialog closed")
		await window.settle(0.8)
	}

	private static func isSelected(_ identifier: String, in window: TakeoverWindow) -> Bool {
		let assistive = NSSelectorFromString("accessibilitySetValue:forAttribute:")
		(NSApplication.shared as NSObject).perform(assistive, with: true as NSNumber, with: "AXEnhancedUserInterface")
		defer { (NSApplication.shared as NSObject).perform(assistive, with: false as NSNumber, with: "AXEnhancedUserInterface") }
		let selector = NSSelectorFromString("isAccessibilitySelected")
		guard let element = ConfirmButtonPressTests.element(identifier, in: window.host), element.responds(to: selector) else { return false }
		typealias Getter = @convention(c) (NSObject, Selector) -> Bool
		return unsafeBitCast(element.method(for: selector), to: Getter.self)(element, selector)
	}
}

@MainActor
@Observable
private final class TestDialog {
	var isShown = false
	var confirmed = 0
}

/// The page under a dialog, asked for key focus again when the dialog closes, as the workspace asks.
private struct UnderDialog: ViewModifier {
	@Bindable var dialog: TestDialog
	@State private var focusRequest = 0
	@Environment(TakeoverCenter.self) private var center

	func body(content: Content) -> some View {
		content
			.environment(\.focusRequest, focusRequest)
			.takeoverConfirm("Go on?", isPresented: $dialog.isShown) {
				ConfirmButton("Go on") { dialog.confirmed += 1 }
			}
			.onChange(of: center.isActive) { _, active in
				if !active { Task { @MainActor in focusRequest += 1 } }
			}
	}
}

private extension View {
	func under(_ dialog: TestDialog) -> some View {
		modifier(UnderDialog(dialog: dialog))
	}
}
