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

		try await AppClock.$override.withValue(AppClock(day: "2026-12-30")) {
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
	}

	@Test func voiceOverOpensTheMenusThatSitOnTheirElementAlready() async throws {
		try await AppClock.$override.withValue(AppClock(day: "2026-11-15")) {
			let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), preferences: InMemoryDefaults())
			await workspace.reopen(document: StubLaunch.budgetDocument)
			let goals = GoalsScreenModel(workspace: workspace)
			await goals.load()
			goals.showArchive(true)
			let archived = try #require(goals.archive.first)
			do {
				let window = TakeoverWindow(size: CGSize(width: 1200, height: 1200)) { GoalsScreen(workspace: workspace, goals: goals).environment(ToastCenter.held()) }
				defer { window.close() }
				try await Self.expectMenu(on: "goal.tires", in: window, has: "Close Goal…")
				try await Self.expectMenu(on: "goal.\(archived.id)", in: window, has: "Reopen Goal")
			}
			do {
				let window = TakeoverWindow(size: CGSize(width: 1200, height: 900)) { AccountsScreen(workspace: workspace) }
				defer { window.close() }
				try await Self.expectMenu(on: "account.checking", in: window, has: "Open Register")
			}
			do {
				let window = TakeoverWindow(size: CGSize(width: 1200, height: 1400)) { AllReports(workspace: workspace) }
				defer { window.close() }
				try await Self.expectMenu(on: "reportRow.netProfit", in: window, has: "Pin to Sidebar")
			}
			do {
				let window = TakeoverWindow { NoteContent(note: "Lunch #food").environment(\.setTagColor) { _, _ in } }
				defer { window.close() }
				try await Self.expectMenu(on: "note.content", in: window, has: "#food")
			}
			#expect(await workspace.perform(.discoverTags))
			let tag = try #require(workspace.tagDirectory.tags.first { !$0.hidden })
			do {
				let window = TakeoverWindow(size: CGSize(width: 600, height: 900)) { TagsSettingsView(workspace: workspace) }
				defer { window.close() }
				try await Self.expectMenu(on: "tag.description.\(tag.name)", in: window, has: TagWords.hide)
			}
			workspace.togglePin(.account(id: "checking"))
			do {
				let window = TakeoverWindow(size: CGSize(width: 300, height: 900)) { SidebarView(model: workspace) }
				defer { window.close() }
				try await Self.expectMenu(on: "sidebar.budget", in: window, has: "Hide from Sidebar")
				try await Self.expectMenu(on: "sidebar.account.checking", in: window, has: "Account Type…")
				try await Self.expectMenu(on: "sidebar.pinned.account.checking", in: window, has: "Unpin")
				try await Self.expectMenu(on: "budgetSwitcher", in: window, has: DocumentWords.renameMenu)
			}
		}

		try await withAllFeaturesBudget { workspace in
			let model = BillsModel(workspace: workspace, page: .automations)
			await model.load()
			await model.startNew(.scheduled)
			model.editing?.draft.name = "Amber lamp"
			model.editing?.own = .account(accountId: TakeoverJourneyTests.checking)
			model.editing?.draft.amount = .exact(amount: 1_100)
			try #require(await model.save())
			let (running, paused) = try #require(model.cards.count > 1 ? (model.cards[0].billId, model.cards[1].billId) : nil, "two scheduled transactions")
			try #require(await model.pause(paused))
			await model.load()
			let window = TakeoverWindow(size: CGSize(width: 1000, height: 1400)) { AutomationsScreen(workspace: workspace, model: model).environment(ToastCenter.held()) }
			defer { window.close() }
			try await Self.expectMenu(on: "scheduled.\(running)", in: window, has: "Edit…")
			try await ConfirmButtonPressTests.press("automations.paused", in: window)
			try await Self.expectMenu(on: "scheduled.\(paused)", in: window, has: "Resume")
		}
	}

	private static func expectMenu(on identifier: String, in window: TakeoverWindow, has title: String, sourceLocation: SourceLocation = #_sourceLocation) async throws {
		let element = try await ConfirmButtonPressTests.find(identifier, in: window)
		let menu = ShownMenu.titles(showing: element)
		#expect(menu.shown, "VO-Shift-M opens \(identifier)'s menu", sourceLocation: sourceLocation)
		#expect(menu.titles.contains(title), "\(identifier)'s menu has \(title): \(menu.titles)", sourceLocation: sourceLocation)
	}
}
