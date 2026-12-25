import Foundation
import Testing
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
		#expect(SidebarLayout().shortcutNumber(of: .magicMoney) == 7)
		#expect(Destination(rawValue: "proposals") == nil, "Proposals is Magic Money now")
	}

	@Test func anOrderSavedBeforeMagicMoneyExistedGetsItAtTheEnd() {
		let layout = SidebarLayout(order: "goals,budget,accounts,bills,reports,insights", hidden: "", startScreen: "")
		#expect(layout.order == [.goals, .budget, .accounts, .bills, .reports, .insights, .magicMoney])
	}

	@Test func moNeeBesideThePageIsNeverOfferedOverTheAskPage() async {
		let workspace = await workspace()
		workspace.go(to: .screen(.budget))
		workspace.perform(.askMoNee)
		#expect(workspace.isAssistantShown, "asked for on another page, it opens")
		workspace.openMagicMoney(.ask)
		#expect(!workspace.isAssistantShown, "arriving on the Ask page closes it")
		#expect(!workspace.offersAssistantPanel)
		workspace.perform(.askMoNee)
		workspace.isAssistantShown.toggle()
		#expect(!workspace.isAssistantShown, "the toggle, ⇧⌘A and ⌘K can't open it there")
		workspace.magicMoneyTab = .connect
		#expect(workspace.offersAssistantPanel)
		#expect(!workspace.isAssistantShown, "and it stays closed until asked")
		workspace.isAssistantShown = true
		workspace.magicMoneyTab = .ask
		#expect(!workspace.isAssistantShown, "switching to Ask in the toolbar closes it too")
		workspace.go(to: .screen(.goals))
		#expect(!workspace.isAssistantShown, "leaving Ask doesn't open it on its own")
	}

	@Test func thePanelsSplitViewClosesMoNeeAndNeverOpensIt() async {
		let workspace = await workspace()
		workspace.go(to: .screen(.budget))
		#expect(workspace.inspectorWrote(true), "a reveal while it's closed is refused")
		#expect(!workspace.isAssistantShown)
		#expect(!workspace.inspectorWrote(false), "an echo of closed changes nothing")
		workspace.isAssistantShown = true
		#expect(!workspace.inspectorWrote(true), "an echo of open, as when Ask is widened, is no open to refuse")
		#expect(workspace.isAssistantShown)
		#expect(!workspace.inspectorWrote(false))
		#expect(!workspace.isAssistantShown, "the split view can close it")
	}

	@Test func eachPaletteCommandOpensThePartItNames() async {
		let workspace = await workspace()
		workspace.perform(.connectAIApp)
		#expect(workspace.destination == .screen(.magicMoney))
		#expect(workspace.magicMoneyTab == .connect)

		workspace.perform(.reviewSuggestions)
		#expect(workspace.magicMoneyTab == .suggestions)

		workspace.go(to: .screen(.budget))
		workspace.perform(.copySnapshot)
		#expect(workspace.destination == .screen(.magicMoney))
		#expect(workspace.magicMoneyTab == .connect)

		workspace.go(to: .screen(.budget))
		workspace.perform(.askMoNee)
		#expect(workspace.isAssistantShown, "Ask opens beside the page")
		#expect(workspace.destination == .screen(.budget))
	}

	@Test func pastingAnAIReplyOpensSuggestionsAndLeavesItTheClipboardToRead() async {
		let workspace = await workspace()
		workspace.perform(.pasteAIReply)
		#expect(workspace.destination == .screen(.magicMoney))
		#expect(workspace.magicMoneyTab == .suggestions)
		#expect(workspace.isReplyPastePending)
	}

	@Test func aiSettingsOpenSettingsOnTheirRow() async {
		let workspace = await workspace()
		workspace.showSettings(target: "assistant.toggle")
		#expect(workspace.isSettingsShown)
		#expect(workspace.settingsTarget == "assistant.toggle")
	}

	@Test func newBillFromThePaletteOpensTheBillEditorOnBills() async {
		let workspace = await workspace()
		#expect(PaletteCommand.newBill.sheet == nil, "no placeholder sheet")
		workspace.perform(.newBill)
		#expect(workspace.destination == .screen(.bills))
		#expect(workspace.pendingNewBill)

		let bills = BillsModel(workspace: workspace)
		bills.startNewIfAsked()
		#expect(bills.editing != nil)
		#expect(bills.editing?.id == nil, "a new bill, not an existing one")
		#expect(!workspace.pendingNewBill)

		bills.editing = nil
		bills.startNewIfAsked()
		#expect(bills.editing == nil, "it opens once per ask")
	}

	@Test func theReviewMenuItemCountsWhatWaits() {
		#expect(MagicMoneyWords.reviewMenu(0) == "Review Suggestions")
		#expect(MagicMoneyWords.reviewMenu(1) == "Review 1 Suggestion")
		#expect(MagicMoneyWords.reviewMenu(3) == "Review 3 Suggestions")
		#expect(MagicMoneyWords.toReview(1) == "1 suggestion to review")
	}
}

/// Dragging a section in the sidebar, its Move Up and Move Down, and the reset.
struct SidebarArrangeTests {
	@Test func aDroppedSectionLandsBeforeTheRowItWasDroppedOn() {
		var layout = SidebarLayout()
		layout.place(.magicMoney, before: .accounts)
		#expect(layout.order == [.budget, .magicMoney, .accounts, .bills, .goals, .reports, .insights])
		layout.place(.budget, before: nil)
		#expect(layout.order.last == .budget, "dropped past the last row, it goes last")
		layout.place(.bills, before: .bills)
		#expect(layout.order == [.magicMoney, .accounts, .bills, .goals, .reports, .insights, .budget], "dropped on itself, nothing moves")
	}

	@Test func moveUpAndDownStepOverHiddenSections() {
		var layout = SidebarLayout(hidden: [.bills])
		#expect(layout.visible == [.budget, .accounts, .goals, .reports, .insights, .magicMoney])
		layout.moveVisible(.goals, by: -1)
		#expect(layout.visible == [.budget, .goals, .accounts, .reports, .insights, .magicMoney])
		layout.moveVisible(.budget, by: 1)
		#expect(layout.visible == [.goals, .budget, .accounts, .reports, .insights, .magicMoney])
		#expect(!layout.canMoveVisible(.goals, by: -1))
		#expect(!layout.canMoveVisible(.magicMoney, by: 1))
		#expect(!layout.canMoveVisible(.bills, by: 1), "a hidden section has no row to move")
	}

	@Test func theOrderSavesWhereSettingsReadsIt() throws {
		let suite = "veritas-sidebar-arrange-\(UUID().uuidString)"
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
