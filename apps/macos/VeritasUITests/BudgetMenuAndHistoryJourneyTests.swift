import XCTest

/// design/layouts.md §7: the Budget menu, Go › Back and Forward through the
/// pages a window showed, and the undo toast after closing an account.
final class BudgetMenuAndHistoryJourneyTests: XCTestCase {
	override func setUp() {
		continueAfterFailure = false
	}

	@MainActor
	private func menuItem(_ app: XCUIApplication, _ menu: String, _ item: String) -> XCUIElement {
		app.menuBars.menuBarItems[menu].click()
		return app.menuBars.menuItems[item]
	}

	@MainActor
	private func openBudget() -> XCUIApplication {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.buttons["envelope.groceries.budgeted"].waitForExistence(timeout: 10))
		return app
	}

	@MainActor
	func testCollapseAllGroupsThenExpandAllGroups() {
		let app = openBudget()
		let groceries = app.buttons["envelope.groceries.budgeted"]
		XCTAssertFalse(menuItem(app, "Budget", "Expand All Groups").isEnabled, "every group is already open")
		app.typeKey(.escape, modifierFlags: [])

		menuItem(app, "Budget", "Collapse All Groups").click()
		XCTAssertTrue(groceries.waitForNonExistence(timeout: 5))
		XCTAssertFalse(menuItem(app, "Budget", "Collapse All Groups").isEnabled, "every group is already folded")
		app.typeKey(.escape, modifierFlags: [])

		menuItem(app, "Budget", "Expand All Groups").click()
		XCTAssertTrue(groceries.waitForExistence(timeout: 5))
	}

	@MainActor
	func testAddGroupAsksForItsName() {
		let app = openBudget()
		menuItem(app, "Budget", "Add Group…").click()
		let sheet = app.descendants(matching: .any)["sheet.newFromMenu"]
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		XCTAssertFalse(sheet.popUpButtons["newFromMenu.group"].exists, "a group goes in no group")
		XCTAssertFalse(sheet.buttons["newFromMenu.add"].isEnabled, "a group needs a name")
		sheet.textFields["newFromMenu.name"].typeText("Travel")
		sheet.buttons["newFromMenu.add"].click()
		XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
		XCTAssertTrue(app.staticTexts["Travel"].waitForExistence(timeout: 5))
		attachScreenshot(of: app, named: "budget-menu-add-group")
	}

	@MainActor
	func testAddEnvelopeWithNothingSelectedAsksForTheGroupToo() {
		let app = openBudget()
		menuItem(app, "Budget", "Add Envelope…").click()
		let sheet = app.descendants(matching: .any)["sheet.newFromMenu"]
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		XCTAssertTrue(sheet.popUpButtons["newFromMenu.group"].exists)
		sheet.textFields["newFromMenu.name"].typeText("Coffee")
		sheet.buttons["newFromMenu.add"].click()
		XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
		XCTAssertTrue(envelopeNamed("Coffee", in: app).waitForExistence(timeout: 5))
	}

	@MainActor
	func testAddEnvelopeWithAnEnvelopeSelectedOpensItsGroupsPrompt() {
		let app = openBudget()
		app.typeKey(.downArrow, modifierFlags: [])
		menuItem(app, "Budget", "Add Envelope…").click()
		XCTAssertFalse(app.descendants(matching: .any)["sheet.newFromMenu"].waitForExistence(timeout: 2), "the selected envelope's group takes it")
		app.typeText("Coffee\r")
		XCTAssertTrue(envelopeNamed("Coffee", in: app).waitForExistence(timeout: 5))
	}

	@MainActor
	func testGoBackAndForwardRetraceThePagesShown() {
		let app = openBudget()
		XCTAssertFalse(menuItem(app, "Go", "Back").isEnabled, "nothing to go back to yet")
		app.typeKey(.escape, modifierFlags: [])

		app.typeKey("2", modifierFlags: .command)
		XCTAssertTrue(app.screen("accounts").waitForExistence(timeout: 5))
		app.typeKey("3", modifierFlags: .command)
		XCTAssertTrue(app.screen("bills").waitForExistence(timeout: 5))

		app.typeKey("[", modifierFlags: .command)
		XCTAssertTrue(app.screen("accounts").waitForExistence(timeout: 5))
		menuItem(app, "Go", "Back").click()
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 5))
		app.typeKey("]", modifierFlags: .command)
		XCTAssertTrue(app.screen("accounts").waitForExistence(timeout: 5))
		menuItem(app, "Go", "Forward").click()
		XCTAssertTrue(app.screen("bills").waitForExistence(timeout: 5))
		XCTAssertFalse(menuItem(app, "Go", "Forward").isEnabled, "nothing ahead")
		app.typeKey(.escape, modifierFlags: [])
	}

	@MainActor
	func testClosingAnAccountOffersUndo() {
		let app = openBudget()
		app.typeKey("2", modifierFlags: .command)
		XCTAssertTrue(app.screen("accounts").waitForExistence(timeout: 5))
		let savings = app.descendants(matching: .any)["account.savings"]
		XCTAssertTrue(savings.waitForExistence(timeout: 5))
		savings.rightClick()
		app.menuItems["Close Account…"].click()
		let sheet = app.descendants(matching: .any)["sheet.closeAccount"]
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		sheet.popUpButtons["closeAccount.destination"].click()
		app.menuItems["Checking"].click()
		sheet.buttons["closeAccount.close"].click()
		XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))

		let undo = app.buttons["toast.undo"]
		XCTAssertTrue(undo.waitForExistence(timeout: 5), "closing offers Undo")
		XCTAssertTrue(app.staticTexts["Closed Savings"].exists)
		attachScreenshot(of: app, named: "close-account-toast")
		undo.click()
		XCTAssertTrue(undo.waitForNonExistence(timeout: 5), "the toast goes")
	}

	/// An envelope's name with its emoji mark reads as one element, not as static text.
	private func envelopeNamed(_ name: String, in app: XCUIApplication) -> XCUIElement {
		app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'envelope.' AND label == %@", name)).firstMatch
	}
}
