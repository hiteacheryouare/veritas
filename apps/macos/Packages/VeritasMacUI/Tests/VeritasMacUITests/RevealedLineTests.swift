import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
@testable import VeritasKit
@testable import VeritasMacUI

/// A line that stops Save can be below what a small window shows. It scrolls into view, and why Save stopped is over the buttons.
@MainActor
@Suite(.serialized, .processGlobals)
struct RevealedLineTests {
	private typealias Press = ConfirmButtonPressTests
	private typealias J = TakeoverJourneyTests
	private static let funMoney = "b07b454d-836a-4659-877c-e69391584e6b"
	private static let diningOut = "fffcd498-80e7-4984-b378-87cee6b5625c"

	private func shown(_ view: some View, _ size: TakeoverSize = .medium, height: CGFloat = WorkspaceWindow.minimumSize.height) -> TakeoverWindow {
		TakeoverWindow(size: CGSize(width: WorkspaceWindow.minimumSize.width, height: height)) { PresentedOnce(size: size) { view } }
	}

	/// The window's frame of an element, or `nil` while it isn't there.
	private func frame(of identifier: String, in window: TakeoverWindow) -> CGRect? {
		let assistive = NSSelectorFromString("accessibilitySetValue:forAttribute:"), app = NSApplication.shared as NSObject
		app.perform(assistive, with: true as NSNumber, with: "AXEnhancedUserInterface")
		defer { app.perform(assistive, with: false as NSNumber, with: "AXEnhancedUserInterface") }
		return (Press.element(identifier, in: window.host) as? any NSAccessibilityElementProtocol).map { window.window.convertFromScreen($0.accessibilityFrame()) }
	}

	private func body(of window: TakeoverWindow) throws -> NSScrollView {
		try #require(window.scrollViews().max { $0.frame.height < $1.frame.height })
	}

	private func comesIntoView(_ line: String, in window: TakeoverWindow, once appears: () async throws -> Void) async throws {
		await window.settle(0.8)
		let scroll = try body(of: window)
		try #require((scroll.documentView?.frame.height ?? 0) > scroll.contentSize.height, "the dialog is taller than the window")
		try #require(scroll.contentView.bounds.minY < 1)
		try await appears()
		_ = try await Press.find(line, in: window)
		let isShown = await window.until(10) {
			guard let line = frame(of: line, in: window) else { return false }
			let body = scroll.convert(scroll.bounds, to: nil)
			return line.minY >= body.minY - 1 && line.maxY <= body.maxY + 1
		}
		#expect(isShown, "\(line) is in view")
		#expect(scroll.contentView.bounds.minY > 0, "it was below the fold")
	}

	@Test func moveMoneysWarning() async throws {
		try await InterestScreens.on {
			let (_, pay) = try await InterestScreens.moveCountedTwice()
			pay.interestCategoryID = "interest"
			pay.interest.type("0")
			await pay.refreshPreview()
			let window = shown(MoveMoneySheet(model: pay), height: 420)
			defer { window.close() }
			try await comesIntoView("moveMoney.countedTwice", in: window) {
				pay.interest.type("100.00")
				await pay.refreshPreview()
			}
		}
	}

	@Test func aCardsWarning() async throws {
		try await withAllFeaturesBudget { workspace in
			let model = CardMoneyModel(workspace: workspace, card: try await SaveAsksForWhatIsThereTests.giftCard(in: workspace), action: .load)
			model.source.kind = .bought
			model.source.paidFromID = J.checking
			model.source.chosenBudget = BudgetPlace(categoryId: nil)
			await model.load()
			model.amount.type("1.00")
			await model.refreshPreview()
			let window = shown(CardMoneySheet(model: model), .small, height: 420)
			defer { window.close() }
			try await comesIntoView("cardMoney.warning", in: window) {
				model.amount.type("9000000.00")
				await model.refreshPreview()
			}
		}
	}

	private func budget(_ workspace: WorkspaceModel) async throws -> BudgetScreenModel {
		let screen = BudgetScreenModel(workspace: workspace, month: J.october)
		await screen.load()
		for (id, target) in [(Self.diningOut, -1_000), (Self.funMoney, 0), (J.groceries, 5_000)] as [(String, Int64)] {
			let row = try #require(screen.envelope(id))
			try #require(await workspace.perform(.setBudget(month: J.october, categoryId: id, amount: row.budgeted - row.available + target)))
		}
		await screen.load()
		return screen
	}

	@Test func coversWarning() async throws {
		try await withAllFeaturesBudget { workspace in
			let screen = try await budget(workspace)
			let cover = screen.coverSplitter(for: try #require(screen.envelope(Self.diningOut)), from: J.groceries)
			await cover.open()
			let row = try #require(cover.rows.first)
			#expect(cover.rows.count == 1)
			let window = shown(BudgetSplit(cover), height: 360)
			defer { window.close() }
			try await comesIntoView("split.warning.0", in: window) {
				cover.setPlace(BudgetPlace(categoryId: Self.funMoney), for: row.id)
				await cover.refresh()
			}
		}
	}

	/// Closing an overspent envelope takes the shortfall from somewhere, which can go below 0 too.
	@Test func closesWarning() async throws {
		try await withAllFeaturesBudget { workspace in
			let screen = try await budget(workspace)
			let close = screen.closer(for: Self.diningOut, name: "Dining out")
			await close.open()
			let row = try #require(close.rows.first)
			close.setPlace(BudgetPlace(categoryId: J.groceries), for: row.id)
			await close.refresh()
			let window = shown(BudgetSplit(close), height: 360)
			defer { window.close() }
			try await comesIntoView("split.warning.0", in: window) {
				close.setPlace(BudgetPlace(categoryId: Self.funMoney), for: row.id)
				await close.refresh()
			}
		}
	}

	@Test func editCardsOtherEnvelope() async throws {
		try await withAllFeaturesBudget { workspace in
			let card = try await SaveAsksForWhatIsThereTests.giftCard(in: workspace)
			let form = CardFormModel(workspace: workspace, purpose: .edit(card)) { _, _ in "coffee" }
			await form.load()
			let window = shown(CardFormSheet(model: form), height: 420)
			defer { window.close() }
			try await comesIntoView("cardForm.envelopeChange", in: window) {
				form.envelope = .existing(categoryId: Self.diningOut)
				await form.refreshBudget()
			}
		}
	}

	/// The words no longer say where to look, so the line and the reason are both on screen.
	@Test func whySaveStoppedIsOverTheButtonsAndTheLineIsInView() async throws {
		try await InterestScreens.on {
			try await PinnedClock.hold { clock in
				let (workspace, pay) = try await InterestScreens.moveCountedTwice()
				pay.interestCategoryID = "interest"
				pay.interest.type("0")
				await pay.refreshPreview()
				let window = shown(MoveMoneySheet(model: pay), height: WorkspaceWindow.minimumSize.height)
				defer { window.close() }
				_ = try await Press.enabled("moveMoney.save", in: window)
				let steps = workspace.stepCount
				try await comesIntoView("moveMoney.countedTwice", in: window) {
					clock.moveOn()
					pay.interest.type("100.00")
					try #require(window.keyDown(.return, at: clock.now))
				}
				let why = Press.spoken(in: try await Press.find("save.stopped", in: window)).joined()
				#expect(why.contains(SaveWords.stopped(.unread, on: nil)), "the button it was pressed on is gone: \(why)")
				let scroll = try body(of: window)
				await window.settle(0.6)
				let stop = try #require(frame(of: "save.stopped", in: window)), save = try #require(frame(of: "moveMoney.useOurs", in: window))
				let line = try #require(frame(of: "moveMoney.countedTwice", in: window))
				#expect(line.minY - scroll.convert(scroll.bounds, to: nil).minY >= Spacing.s3 - 1, "there's room under the line")
				#expect(stop.maxY <= scroll.convert(scroll.bounds, to: nil).minY + 1, "it's outside the part that scrolls")
				#expect(stop.minY >= save.maxY, "and over the buttons")
				#expect(workspace.stepCount == steps && window.center.entries.count == 1)
			}
		}
	}
}
