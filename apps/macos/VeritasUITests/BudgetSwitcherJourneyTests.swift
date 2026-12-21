import XCTest

/// Switching budgets as Actual does: the budget's name at the top of the
/// sidebar lists recent budgets, as does File › Open Recent, and choosing one
/// closes this budget and opens that one in the same window. Against the real
/// core, so each switch goes through the writer lock and each budget is a
/// `.veritas` file in the test panels' scratch folder.
final class BudgetSwitcherJourneyTests: XCTestCase {
	override func setUp() {
		continueAfterFailure = false
	}

	@MainActor
	func testTheSidebarAndOpenRecentSwitchBetweenTwoBudgets() {
		let app = XCUIApplication()
		app.launchArguments = ["-ApplePersistenceIgnoreState", "YES", "-VeritasRealCore", "YES"]
		app.launch()
		XCTAssertTrue(app.buttons["newBudget"].waitForExistence(timeout: 10))
		app.buttons["newBudget"].click()
		createBudget(named: "Household", account: "Everyday", in: app)

		let switcher = app.descendants(matching: .any)["budgetSwitcher"]
		XCTAssertTrue(waitUntil { self.text(of: switcher).contains("Household") }, text(of: switcher))
		switcher.click()
		XCTAssertFalse(recentBudget("Household", in: switcher).exists, "the open budget isn't offered again")
		switcher.menuItems["New Budget…"].click()
		createBudget(named: "Side business", account: "Business checking", in: app, first: false)
		XCTAssertTrue(waitUntil { self.text(of: switcher).contains("Side business") }, text(of: switcher))

		switcher.click()
		let household = recentBudget("Household", in: switcher)
		XCTAssertTrue(household.waitForExistence(timeout: 5), "the first budget is in the list")
		attachScreenshot(of: app, named: "budget-switcher-menu", wholeScreen: true)
		household.click()
		XCTAssertTrue(waitUntil { self.text(of: switcher).contains("Household") }, text(of: switcher))
		XCTAssertTrue(sidebarAccount(named: "Everyday", in: app).waitForExistence(timeout: 10), "its accounts are back")
		XCTAssertFalse(sidebarAccount(named: "Business checking", in: app).exists)
		XCTAssertFalse(app.descendants(matching: .any)["readOnlyBanner"].exists, "the budget closed before this one opened, so it's writable")

		let file = app.menuBars.menuBarItems["File"]
		file.click()
		let openRecent = file.menuItems["Open Recent"]
		openRecent.hover()
		let business = recentBudget("Side business", in: openRecent)
		XCTAssertTrue(business.waitForExistence(timeout: 5))
		attachScreenshot(of: app, named: "open-recent-menu", wholeScreen: true)
		business.click()
		XCTAssertTrue(waitUntil { self.text(of: switcher).contains("Side business") }, text(of: switcher))
		XCTAssertTrue(sidebarAccount(named: "Business checking", in: app).waitForExistence(timeout: 10))
	}

	/// Ryan's report: closing the window and coming back made him import again.
	@MainActor
	func testClosingTheWindowAndOpeningANewOneReopensTheBudget() {
		let app = XCUIApplication()
		app.launchArguments = ["-ApplePersistenceIgnoreState", "YES", "-VeritasRealCore", "YES"]
		app.launch()
		XCTAssertTrue(app.buttons["newBudget"].waitForExistence(timeout: 10))
		app.buttons["newBudget"].click()
		createBudget(named: "Household", account: "Everyday", in: app)

		app.typeKey("w", modifierFlags: .command)
		XCTAssertTrue(app.windows.firstMatch.waitForDisappearance(timeout: 10), "the window closed")
		let file = app.menuBars.menuBarItems["File"]
		file.click()
		file.menuItems["New Window"].click()

		let switcher = app.descendants(matching: .any)["budgetSwitcher"]
		XCTAssertTrue(waitUntil { self.text(of: switcher).contains("Household") }, "the budget opens again: \(text(of: switcher))")
		XCTAssertTrue(sidebarAccount(named: "Everyday", in: app).waitForExistence(timeout: 10), "with its accounts")
		XCTAssertFalse(app.descendants(matching: .any)["readOnlyBanner"].exists, "the closed window let it go")
		XCTAssertFalse(app.buttons["newBudget"].exists, "no first-launch screen")
		attachScreenshot(of: app, named: "budget-reopened")
	}

	@MainActor
	func testDeletingAnotherBudgetMovesItToTheTrashAfterAsking() {
		let app = XCUIApplication()
		app.launchArguments = ["-ApplePersistenceIgnoreState", "YES", "-VeritasRealCore", "YES"]
		app.launch()
		XCTAssertTrue(app.buttons["newBudget"].waitForExistence(timeout: 10))
		app.buttons["newBudget"].click()
		createBudget(named: "Household", account: "Everyday", in: app)
		let switcher = app.descendants(matching: .any)["budgetSwitcher"]
		switcher.click()
		switcher.menuItems["New Budget…"].click()
		createBudget(named: "Side business", account: "Business checking", in: app, first: false)
		XCTAssertTrue(waitUntil { self.text(of: switcher).contains("Side business") }, text(of: switcher))

		let file = app.menuBars.menuBarItems["File"]
		file.click()
		let deleteMenu = file.menuItems["Delete Budget"]
		deleteMenu.hover()
		deleteMenu.menuItems["Household…"].click()
		let confirm = app.buttons["deleteBudget.confirm"]
		XCTAssertTrue(confirm.waitForExistence(timeout: 5))
		XCTAssertTrue(app.staticTexts["Delete \u{201C}Household\u{201D}?"].exists || app.staticTexts["Delete \"Household\"?"].exists, "the dialog names the budget")
		XCTAssertTrue(app.staticTexts["Household.veritas moves to the Trash."].exists, "the file goes to the Trash")
		attachScreenshot(of: app, named: "delete-budget-dialog", wholeScreen: true)
		confirm.click()
		XCTAssertTrue(confirm.waitForDisappearance())

		switcher.click()
		XCTAssertFalse(recentBudget("Household", in: switcher).exists, "it's gone from the list")
		app.typeKey(.escape, modifierFlags: [])
		XCTAssertTrue(waitUntil { self.text(of: switcher).contains("Side business") }, "the open budget is untouched")
	}

	/// Ryan: "right-clicking the budget tab in the sidebar and there being a
	/// rename field there." The file is renamed in its folder, and Open
	/// Recent lists it under the new name.
	@MainActor
	func testRightClickingTheBudgetNameRenamesItInPlace() {
		let app = XCUIApplication()
		app.launchArguments = ["-ApplePersistenceIgnoreState", "YES", "-VeritasRealCore", "YES"]
		app.launch()
		XCTAssertTrue(app.buttons["newBudget"].waitForExistence(timeout: 10))
		app.buttons["newBudget"].click()
		createBudget(named: "Household", account: "Everyday", in: app)
		let switcher = app.descendants(matching: .any)["budgetSwitcher"]
		XCTAssertTrue(waitUntil { self.text(of: switcher).contains("Household") }, text(of: switcher))

		switcher.rightClick()
		let rename = app.menuItems["budgetSwitcher.rename"]
		XCTAssertTrue(rename.waitForExistence(timeout: 5), "the right-click menu offers Rename…")
		rename.click()
		let field = app.textFields["budgetSwitcher.nameField"]
		XCTAssertTrue(field.waitForExistence(timeout: 5), "the name turns into a field")
		attachScreenshot(of: app, named: "budget-rename-field")
		field.typeKey("a", modifierFlags: .command)
		field.typeText("Our money\r")
		XCTAssertTrue(waitUntil { self.text(of: switcher).contains("Our money") }, text(of: switcher))
		XCTAssertFalse(app.descendants(matching: .any)["readOnlyBanner"].exists)

		switcher.click()
		XCTAssertTrue(switcher.menuItems["budgetSwitcher.rename"].exists, "the switcher's own menu offers it too")
		switcher.menuItems["budgetSwitcher.rename"].click()
		XCTAssertTrue(field.waitForExistence(timeout: 5))
		field.typeKey(.escape, modifierFlags: [])
		XCTAssertTrue(waitUntil { self.text(of: switcher).contains("Our money") }, "Escape keeps the name: \(self.text(of: switcher))")

		let file = app.menuBars.menuBarItems["File"]
		file.click()
		let openRecent = file.menuItems["Open Recent"]
		openRecent.hover()
		XCTAssertFalse(recentBudget("Household", in: openRecent).exists, "the old name isn't left behind as another budget")
		app.typeKey(.escape, modifierFlags: [])
	}

	@MainActor
	/// Every budget in a run is saved to one folder, so only the first is asked about it.
	private func createBudget(named name: String, account: String, in app: XCUIApplication, first: Bool = true) {
		app.createBudgetThroughOnboarding(named: name, account: account, balance: "100", asksAboutFolder: first)
	}

	/// A recent budget's item in one menu, by its identifier or, where a menu
	/// drops identifiers, by the name it starts with. The sidebar's menu and
	/// File › Open Recent list the same budgets, and the menu bar's menus are
	/// always in the tree, so each query names the menu it means. Delete
	/// Budget's submenu names budgets too, each ending in an ellipsis.
	@MainActor
	private func recentBudget(_ name: String, in menu: XCUIElement) -> XCUIElement {
		menu.menuItems.matching(NSPredicate(format: "identifier == %@ OR (title BEGINSWITH %@ AND NOT title ENDSWITH %@)", "recentBudget.\(name)", name, "\u{2026}")).element
	}

	@MainActor
	private func sidebarAccount(named name: String, in app: XCUIApplication) -> XCUIElement {
		app.descendants(matching: .any)
			.matching(NSPredicate(format: "identifier BEGINSWITH 'sidebar.account.' AND (label CONTAINS %@ OR value CONTAINS %@)", name, name))
			.firstMatch
	}

	private func waitUntil(_ condition: @escaping () -> Bool) -> Bool {
		let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
		return XCTWaiter().wait(for: [expectation], timeout: 10) == .completed
	}

	@MainActor
	private func text(of element: XCUIElement) -> String {
		[element.label, element.value as? String, element.title].compactMap(\.self).joined(separator: " ")
	}
}
