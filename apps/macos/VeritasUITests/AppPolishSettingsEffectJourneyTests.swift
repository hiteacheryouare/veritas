import XCTest

/// What the new settings do once set, beyond holding their value in Settings:
/// where a budget opens, and which help the experience level shows.
final class AppPolishSettingsEffectJourneyTests: XCTestCase {
	override func setUp() {
		continueAfterFailure = false
	}

	@MainActor
	func testANewWindowOpensOnTheChosenStartScreen() {
		let app = XCUIApplication.veritas(stub: "open", ["-sidebar.startScreen", "accounts"])
		XCTAssertTrue(app.screen("accounts").waitForExistence(timeout: 10), "Settings › Sidebar › Start on")
		XCTAssertFalse(app.screen("budget").exists)
	}

	@MainActor
	func testAHiddenSectionLeavesTheSidebarButStaysInGoToAnything() {
		let app = XCUIApplication.veritas(stub: "open", ["-sidebar.hidden", "bills,goals"])
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		XCTAssertFalse(app.sidebar("bills").exists)
		XCTAssertFalse(app.sidebar("goals").exists)
		XCTAssertTrue(app.sidebar("accounts").exists)
		app.screen("budget").click()
		app.typeKey("k", modifierFlags: .command)
		let field = app.textFields["palette.field"]
		XCTAssertTrue(field.waitForExistence(timeout: 5))
		field.typeText("bills\r")
		XCTAssertTrue(app.screen("bills").waitForExistence(timeout: 5), "a hidden section is still one search away")
	}

	/// Product bug, left failing: closing a budget sets the destination to
	/// `Destination.start` directly, which is `.screen(.insights)` here, and
	/// the window draws only a placeholder titled Insights for it. The model
	/// test `PreferencesAcrossLaunchesTests.testSwitchingBudgetsWithInsightsAsTheStartScreenOpensForecast`
	/// shows the same thing without the UI.
	@MainActor
	func testSwitchingBudgetsWithInsightsAsTheStartScreenOpensForecast() {
		let app = XCUIApplication()
		app.launchArguments = ["-ApplePersistenceIgnoreState", "YES", "-VeritasRealCore", "YES", "-sidebar.startScreen", "insights"]
		app.launch()
		XCTAssertTrue(app.buttons["newBudget"].waitForExistence(timeout: 10))
		app.buttons["newBudget"].click()
		app.createBudgetThroughOnboarding(named: "Household", account: "Everyday", balance: "100")
		let switcher = app.descendants(matching: .any)["budgetSwitcher"]
		XCTAssertTrue(switcher.waitForExistence(timeout: 10))
		switcher.click()
		switcher.menuItems["New Budget…"].click()
		app.createBudgetThroughOnboarding(named: "Side business", account: "Business checking", balance: "100", asksAboutFolder: false)

		switcher.click()
		let household = switcher.menuItems.matching(NSPredicate(format: "identifier == %@ OR (title BEGINSWITH %@ AND NOT title ENDSWITH %@)", "recentBudget.Household", "Household", "\u{2026}")).element
		XCTAssertTrue(household.waitForExistence(timeout: 5))
		household.click()
		XCTAssertTrue(app.screen("forecast").waitForExistence(timeout: 10), "Insights opens on its first page, Forecast")
		XCTAssertFalse(app.screen("insights").exists, "not the blank placeholder")
	}

	/// New to budgeting turns explainers on everywhere, including the sheets
	/// the window itself presents: the Connect page, Move money and the
	/// withholding sheet.
	///
	/// Product bug, left failing: `WorkspaceWindow` sets `.environment(\.experienceLevel, …)`
	/// on its content, and attaches its `.sheet` modifiers outside that, so
	/// those sheets read the default level, Some experience, and never show
	/// an explainer.
	@MainActor
	func testANewcomerSeesTheExplainerOnTheSnapshot() {
		let app = XCUIApplication.veritas(stub: "open", ["-experienceLevel", "new"])
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		XCTAssertTrue(app.descendants(matching: .any)["explainer"].firstMatch.waitForExistence(timeout: 5), "the Budget screen explains itself")
		app.screen("budget").click()
		app.typeKey("k", modifierFlags: .command)
		let field = app.textFields["palette.field"]
		XCTAssertTrue(field.waitForExistence(timeout: 5))
		field.typeText("copy snapshot\r")
		let snapshot = app.descendants(matching: .any)["magicMoney.snapshot"].firstMatch
		XCTAssertTrue(snapshot.waitForExistence(timeout: 5))
		let explainer = snapshot.descendants(matching: .any)["explainer"].firstMatch
		XCTAssertTrue(explainer.waitForExistence(timeout: 5), "the snapshot says nothing is sent from here")
	}
}
