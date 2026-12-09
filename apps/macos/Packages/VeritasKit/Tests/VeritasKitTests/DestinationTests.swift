import Testing
import VeritasKit

struct DestinationTests {
	@Test func everyDestinationSurvivesSceneStorage() {
		let destinations = Screen.allCases.map(Destination.screen) + [
			.account(id: "a1b2"), .account(id: "with:colon"), .goal(id: "g1"),
			.combined(.all), .combined(.onBudget), .combined(.offBudget),
			.report(.standard(.cashFlow)), .report(.custom(id: "r:1")), .report(.card(id: "w1"))
		]
		for destination in destinations {
			#expect(Destination(rawValue: destination.rawValue) == destination)
		}
	}

	@Test func unknownStoredValuesAreIgnored() {
		#expect(Destination(rawValue: "") == nil)
		#expect(Destination(rawValue: "ledger") == nil)
		#expect(Destination(rawValue: "account:") == nil)
		#expect(Destination(rawValue: "dashboard") == nil, "Dashboard is Reports now")
		#expect(Destination(rawValue: "goal:") == nil)
		#expect(Destination(rawValue: "combined:") == nil)
		#expect(Destination(rawValue: "combined:closed") == nil)
		#expect(Destination(rawValue: "report:") == nil)
		#expect(Destination(rawValue: "report:standard:nope") == nil)
		#expect(Destination(rawValue: "report:netProfit") == nil, "Net Profit is a screen, not a report destination")
	}

	@Test func commandDigitsFollowTheSidebarOrder() {
		#expect(Screen.sections.map(\.shortcutNumber) == [1, 2, 3, 4, 5, 6])
		#expect(Screen.sections.map(\.title) == ["Budget", "Accounts", "Bills", "Goals", "Reports", "Insights"])
		#expect(Screen.settings.shortcutNumber == nil)
		#expect(Screen.netProfit.shortcutNumber == nil)
	}

	@Test func pagesBelongToTheirSection() {
		#expect(Screen.reports.pages.map(\.title) == ["Net Profit", "Sankey", "Custom reports"])
		#expect(Screen.insights.pages.map(\.title) == ["Forecast", "What-ifs", "Wrapped", "Statements", "Tax"])
		#expect(Destination.screen(.sankey).section == .reports)
		#expect(Destination.screen(.tax).section == .insights)
		#expect(Destination.account(id: "x").section == .accounts)
		#expect(Destination.combined(.all).section == .accounts)
		#expect(!Destination.combined(.onBudget).marksSectionRow, "the combined register has its own sidebar row")
		#expect(Destination.goal(id: "x").section == .goals)
		#expect(Destination.report(.custom(id: "x")).section == .reports)
		#expect(Destination.screen(.settings).section == .settings)
	}

	@Test func theSidebarIsAShortFixedList() {
		#expect(Screen.sections.map(\.title) == ["Budget", "Accounts", "Bills", "Goals", "Reports", "Insights"])
		#expect(Screen.bills.siblings == [.bills, .rules])
		#expect(Screen.rules.siblings == [.bills, .rules])
		#expect(Screen.tax.siblings == Screen.insights.pages)
		#expect(Screen.budget.siblings.isEmpty)
	}
}
