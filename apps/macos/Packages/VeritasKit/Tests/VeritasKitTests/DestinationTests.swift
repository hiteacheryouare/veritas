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
		#expect(Screen.sections.map(\.shortcutNumber) == [1, 2, 3, 4, 5, 6, 7, 8, 9])
		#expect(Screen.sections.map(\.title) == ["Budget", "Wallet", "Accounts", "Bills", "Automations", "Goals", "Reports", "Forecast", "Magic Money"])
		#expect(Screen.settings.shortcutNumber == nil)
		#expect(Screen.netProfit.shortcutNumber == nil)
	}

	@Test func commandDigitsFollowAReorderedSidebarAndSkipHiddenSections() {
		let layout = SidebarLayout(order: [.goals, .budget, .accounts, .bills, .reports, .forecast], hidden: [.budget, .reports])
		#expect(layout.shortcutNumber(of: .goals) == 1)
		#expect(layout.shortcutNumber(of: .wallet) == 2)
		#expect(layout.shortcutNumber(of: .accounts) == 3)
		#expect(layout.shortcutNumber(of: .bills) == 4)
		#expect(layout.shortcutNumber(of: .forecast) == 5)
		#expect(layout.shortcutNumber(of: .budget) == nil)
		#expect(layout.shortcutNumber(of: .reports) == nil)
	}

	@Test func aHiddenStartScreenFallsBackToTheFirstSectionShown() {
		#expect(SidebarLayout(order: [.bills, .budget], hidden: [.accounts], startScreen: .accounts).start == .bills)
		#expect(SidebarLayout(hidden: [.goals], startScreen: .bills).start == .bills)
	}

	@Test func hidingAccountsHidesTheAccountRowsAndCombinedRegisters() {
		let shown = SidebarLayout()
		#expect(shown.entries.contains(.combinedRegisters))
		#expect(shown.entries.contains(.accountGroups))
		let hidden = SidebarLayout(hidden: [.accounts])
		#expect(!hidden.entries.contains(.section(.accounts)))
		#expect(!hidden.entries.contains(.combinedRegisters), "Ryan, 2026-12-17")
		#expect(!hidden.entries.contains(.accountGroups))
	}

	@Test func pagesBelongToTheirSection() {
		#expect(Screen.reports.pages.map(\.title) == ["Net profit", "Money flow", "Statements", "Tax", "Wrapped"])
		#expect(Screen.forecast.pages.map(\.title) == ["What-ifs"])
		#expect(Destination.screen(.sankey).section == .reports)
		#expect(Destination.screen(.tax).section == .reports, "Statements, Tax and Wrapped look back, so they sit under Reports")
		#expect(Destination.screen(.whatIfs).section == .forecast)
		#expect(Destination.account(id: "x").section == .accounts)
		#expect(Destination.combined(.all).section == .accounts)
		#expect(!Destination.combined(.onBudget).marksSectionRow, "the combined register has its own sidebar row")
		#expect(Destination.goal(id: "x").section == .goals)
		#expect(Destination.report(.custom(id: "x")).section == .reports)
		#expect(Destination.screen(.settings).section == .settings)
	}

	@MainActor @Test func reportsOpensOnTheTabLastUsed() {
		let defaults = InMemoryDefaults()
		let model = WorkspaceModel(library: MappingsFakeLibrary(session: MappingsFakeSession()), format: MoneyFormat(), preferences: defaults)
		model.open(section: .reports)
		#expect(model.destination == .screen(.reports), "nothing used yet")
		model.go(to: .screen(.tax))
		model.open(section: .budget)
		model.open(section: .reports)
		#expect(model.destination == .screen(.tax))
		model.go(to: .screen(.netProfit))
		model.open(section: .reports)
		#expect(model.destination == .screen(.tax), "a report opened full size isn't a tab")
		model.go(to: .screen(.reports))
		#expect(model.destination == .screen(.reports), "the Dashboard tab and Back to Reports go to the dashboard itself")
	}

	@Test func aWindowLeftOnCustomReportsReopensOnReports() {
		#expect(Destination(rawValue: "customReports") == .screen(.reports))
	}

	@Test func theSidebarIsAShortFixedList() {
		#expect(Screen.sections.map(\.title) == ["Budget", "Wallet", "Accounts", "Bills", "Automations", "Goals", "Reports", "Forecast", "Magic Money"])
		#expect(Screen.bills.siblings.isEmpty)
		#expect(Screen.automations.siblings == [.automations, .rules])
		#expect(Screen.rules.siblings == [.automations, .rules])
		#expect(Screen.forecast.siblings == [.forecast, .whatIfs])
		#expect(Screen.whatIfs.siblings == [.forecast, .whatIfs])
		#expect(Screen.reports.siblings.map(\.siblingTitle) == ["Dashboard", "Statements", "Tax", "Wrapped"])
		#expect(Screen.tax.siblings == Screen.reports.siblings)
		#expect(Screen.netProfit.siblings.isEmpty, "a report opened from the dashboard shows Back in place of the tabs")
		#expect(Screen.budget.siblings.isEmpty)
	}
}
