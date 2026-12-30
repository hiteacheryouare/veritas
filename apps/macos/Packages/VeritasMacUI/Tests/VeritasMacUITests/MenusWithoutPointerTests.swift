import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
import VeritasTestSupport
@testable import VeritasMacUI

/// Every row and card with a context menu opens it for VoiceOver with VO-Shift-M, not only with a right-click.
@MainActor
@Suite(.serialized, .processGlobals)
struct MenusWithoutPointerTests {
	@Test func voiceOverOpensEveryRowAndCardMenu() async throws {
		try await AppClock.$override.withValue(AppClock(day: "2026-11-15")) {
			for months in [1, 3] {
				let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), preferences: InMemoryDefaults())
				await workspace.reopen(document: StubLaunch.budgetDocument)
				workspace.chooseMonthCount(months)
				let screen = BudgetScreenModel(workspace: workspace, month: StubBudget.month)
				await screen.load()
				let window = TakeoverWindow(size: CGSize(width: 1400, height: 900)) { BudgetScreen(workspace: workspace, screen: screen) }
				defer { window.close() }
				try await Self.expectMenu(on: "envelope.groceries", in: window, has: "Add Note…")
				if months > 1 {
					try await Self.expectMenu(on: "envelope.groceries.\(screen.month.firstDay.prefix(7))", in: window, has: "Add Note…")
				}
			}
		}

		try await withAllFeaturesBudget { workspace in
			let bills = BillsModel(workspace: workspace)
			await bills.load()
			let card = try #require(bills.cards.first)
			let stopped = try #require(bills.bills.first { $0.draft != nil && $0.id != card.billId }, "a second bill, so its id isn't the bill card's")
			let paid = try #require(bills.overview?.paidCards.first, "the budget has a paid bill")
			let calendar = BillCalendarModel(workspace: workspace)
			await calendar.load()
			let day = try #require(calendar.weeks.joined().first { !(calendar.day($0.id)?.entries ?? []).isEmpty }, "a day in the month has a bill")
			let entry = try #require(calendar.day(day.id)?.entries.first)
			do {
				let window = TakeoverWindow(size: CGSize(width: 900, height: 900)) {
					VStack {
						BillCardView(card: card, model: bills, showsDetails: false, isSelected: false, paying: .constant(nil))
						PaidCardView(card: paid, model: bills)
						StoppedBillCard(bill: stopped, model: bills)
						CalendarEntryCard(entry: entry, date: day.id, model: bills, isFocused: false, paying: .constant(nil))
					}
				}
				defer { window.close() }
				try await Self.expectMenu(on: "bill.\(card.billId)", in: window, has: "Edit…")
				try await Self.expectMenu(on: "paid.\(paid.billId)", in: window, has: "Edit…")
				try await Self.expectMenu(on: "bill.\(stopped.id)", in: window, has: "Edit…")
				try await Self.expectMenu(on: "calendar.\(entry.key)", in: window, has: "Edit…")
			}

			let rules = RulesModel(workspace: workspace)
			await rules.load()
			let rule = try #require(rules.rules.first { if case .editable = $0.access { true } else { false } })
			do {
				let window = TakeoverWindow(size: CGSize(width: 1200, height: 900)) { RulesScreen(workspace: workspace, model: rules) }
				defer { window.close() }
				try await Self.expectMenu(on: "rule.\(rule.id)", in: window, has: "Edit…")
			}

			try await PageKeysUnderDialogTests.addGiftCards(to: workspace)
			let wallet = WalletModel(workspace: workspace)
			await wallet.reload()
			let section = try #require(wallet.sections.first)
			do {
				let window = TakeoverWindow(size: CGSize(width: 1200, height: 1000)) { WalletScreen(workspace: workspace, wallet: wallet) }
				defer { window.close() }
				try await Self.expectMenu(on: "wallet.\(section.kind)", in: window, has: WalletWords.addCard)
			}
		}
	}

	private static func expectMenu(on identifier: String, in window: TakeoverWindow, has title: String, sourceLocation: SourceLocation = #_sourceLocation) async throws {
		let element = try await ConfirmButtonPressTests.find(identifier, in: window)
		let menu = ShownMenu.titles(showing: element)
		#expect(menu.shown, "VO-Shift-M opens \(identifier)'s menu", sourceLocation: sourceLocation)
		#expect(menu.titles.contains(title), "\(identifier)'s menu has \(title): \(menu.titles)", sourceLocation: sourceLocation)
	}
}
