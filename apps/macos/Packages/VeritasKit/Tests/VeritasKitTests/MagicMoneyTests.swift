import Foundation
import Testing
import VeritasTestSupport
@testable import VeritasKit

/// Magic Money's front doors: the sidebar, ⌘K and the menus all land on the
/// part of it they name.
@MainActor
struct MagicMoneyTests {
	func workspace() async -> WorkspaceModel {
		let workspace = WorkspaceModel(library: SharedBudgetLibrary(session: ProposalFakeSession()), format: MoneyFormat())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		return workspace
	}

	@Test func magicMoneyIsASidebarSectionWithItsOwnShortcut() {
		#expect(Screen.sections.last == .magicMoney)
		#expect(Screen.magicMoney.title == "Magic Money")
		#expect(SidebarLayout().shortcutNumber(of: .magicMoney) == 9)
		#expect(Destination(rawValue: "proposals") == nil, "Proposals is Magic Money now")
	}

	@Test func anOrderSavedBeforeMagicMoneyExistedGetsItAtTheEnd() {
		let layout = SidebarLayout(order: "goals,budget,accounts,bills,reports,forecast", hidden: "", startScreen: "")
		#expect(layout.order == [.goals, .budget, .wallet, .accounts, .bills, .reports, .forecast, .automations, .magicMoney])
	}

	@Test func eachPaletteCommandOpensThePartItNames() async {
		let workspace = await workspace()
		workspace.perform(.connectAIApp)
		#expect(workspace.destination == .screen(.magicMoney))
		#expect(workspace.magicMoneyPart == .connection)

		workspace.perform(.reviewSuggestions)
		#expect(workspace.magicMoneyPart == .suggestions)

		workspace.go(to: .screen(.budget))
		workspace.perform(.copySnapshot)
		#expect(workspace.destination == .screen(.magicMoney))
		#expect(workspace.magicMoneyPart == .snapshot)
	}

	@Test func pastingAnAIReplyOpensSuggestionsAndLeavesItTheClipboardToRead() async {
		let workspace = await workspace()
		workspace.perform(.pasteAIReply)
		#expect(workspace.destination == .screen(.magicMoney))
		#expect(workspace.magicMoneyPart == .suggestions)
		#expect(workspace.isReplyPastePending)
	}

	@Test func aiSettingsOpenSettingsOnTheirRow() async {
		let workspace = await workspace()
		workspace.showSettings(target: "magicMoney.access")
		#expect(workspace.isSettingsShown)
		#expect(workspace.settingsTarget == "magicMoney.access")
	}

	@Test func newBillFromThePaletteOpensTheBillEditorOnBills() async {
		let workspace = await workspace()
		#expect(PaletteCommand.newBill.sheet == nil, "no placeholder sheet")
		workspace.perform(.newBill)
		#expect(workspace.destination == .screen(.bills))
		#expect(workspace.pendingNewBill == .bill)

		let bills = BillsModel(workspace: workspace)
		await bills.startNewIfAsked()
		#expect(bills.editing != nil)
		#expect(bills.editing?.id == nil, "a new bill, not an existing one")
		#expect(workspace.pendingNewBill == nil)

		bills.editing = nil
		await bills.startNewIfAsked()
		#expect(bills.editing == nil, "it opens once per ask")
	}

	@Test func theReviewMenuItemCountsWhatWaits() {
		#expect(MagicMoneyWords.reviewMenu(0) == "Review Suggestions")
		#expect(MagicMoneyWords.reviewMenu(1) == "Review 1 Suggestion")
		#expect(MagicMoneyWords.reviewMenu(3) == "Review 3 Suggestions")
	}
}

/// Dragging a section in the sidebar, its Move Up and Move Down, and the reset.
struct SidebarArrangeTests {
	@Test func aDroppedSectionLandsBeforeTheRowItWasDroppedOn() {
		var layout = SidebarLayout()
		layout.place(.magicMoney, before: .accounts)
		#expect(layout.order == [.budget, .wallet, .magicMoney, .accounts, .bills, .automations, .goals, .reports, .forecast])
		layout.place(.budget, before: nil)
		#expect(layout.order.last == .budget, "dropped past the last row, it goes last")
		layout.place(.bills, before: .bills)
		#expect(layout.order == [.wallet, .magicMoney, .accounts, .bills, .automations, .goals, .reports, .forecast, .budget], "dropped on itself, nothing moves")
	}

	@Test func moveUpAndDownStepOverHiddenSections() {
		var layout = SidebarLayout(hidden: [.bills, .automations])
		#expect(layout.visible == [.budget, .wallet, .accounts, .goals, .reports, .forecast, .magicMoney])
		layout.moveVisible(.goals, by: -1)
		#expect(layout.visible == [.budget, .wallet, .goals, .accounts, .reports, .forecast, .magicMoney])
		layout.moveVisible(.budget, by: 1)
		#expect(layout.visible == [.wallet, .budget, .goals, .accounts, .reports, .forecast, .magicMoney])
		#expect(!layout.canMoveVisible(.wallet, by: -1))
		#expect(!layout.canMoveVisible(.magicMoney, by: 1))
		#expect(!layout.canMoveVisible(.bills, by: 1), "a hidden section has no row to move")
	}

	@Test func theOrderSavesWhereSettingsReadsIt() throws {
		let suite = TestDefaults.suite("veritas-sidebar-arrange")
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }
		var layout = SidebarLayout.stored(in: defaults)
		layout.place(.reports, before: .budget)
		layout.save(to: defaults)
		#expect(defaults.string(forKey: SidebarLayout.orderKey)?.hasPrefix("reports,budget") == true)
		var reread = SidebarLayout.stored(in: defaults)
		#expect(reread.order.first == .reports)
		reread.resetOrder()
		#expect(reread.order == Screen.sections)
	}
}
