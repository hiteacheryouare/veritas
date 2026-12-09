import XCTest

/// Importing a YNAB export against the stub: the basics, the account types with
/// no default and Accept suggested, the income question, a name clash, the review
/// and the new budget it makes (D86 phase 4, YNAB-4 to YNAB-8).
final class YnabImportJourneyTests: XCTestCase {
	override func setUp() {
		continueAfterFailure = false
	}

	private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
		app.descendants(matching: .any)[id]
	}

	@MainActor
	func testTheFileMenuOffersTheYnabEntry() {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.buttons["envelope.groceries.budgeted"].waitForExistence(timeout: 10))
		app.menuBars.menuBarItems["File"].click()
		XCTAssertTrue(app.menuItems["Import from YNAB…"].isEnabled)
		app.typeKey(.escape, modifierFlags: [])
	}

	@MainActor
	func testTheBasicsNameTheBudgetAndCancelLeavesItAlone() {
		let app = openYnabSheet(choosingCurrency: false)
		XCTAssertTrue(element(app, "ynab.name").exists)
		XCTAssertTrue(element(app, "ynab.currency").exists)
		XCTAssertTrue(element(app, "ynab.numberFormat").exists)
		XCTAssertFalse(app.buttons["ynab.continue"].isEnabled, "the currency is never chosen for the user")
		chooseUSD(app)
		XCTAssertTrue(app.buttons["ynab.continue"].waitForEnabled())
		attachScreenshot(of: app, named: "ynab-basics")
		app.buttons["ynab.cancel"].click()
		XCTAssertTrue(element(app, "sheet.ynabImport").waitForDisappearance())
	}

	@MainActor
	func testEveryAccountNeedsATypeAndAcceptSuggestedSetsOnlyTheCreditCard() {
		let app = openYnabSheet()
		goToAccounts(app)
		XCTAssertTrue(app.buttons["ynab.continue"].waitForReady())
		XCTAssertFalse(app.buttons["ynab.continue"].isEnabled, "no account has a type yet")
		XCTAssertTrue(app.buttons["ynab.acceptSuggested"].waitForEnabled())
		app.buttons["ynab.acceptSuggested"].click()
		XCTAssertTrue(app.buttons["ynab.acceptSuggested"].waitForDisabled(), "only the card had a proposal")
		XCTAssertTrue(app.buttons["ynab.continue"].waitForReady())
		XCTAssertFalse(app.buttons["ynab.continue"].isEnabled, "Checking still has no type")

		element(app, "ynab.account.0.type").click()
		app.menuItems["Checking"].click()
		XCTAssertTrue(app.buttons["ynab.continue"].waitForEnabled())
		attachScreenshot(of: app, named: "ynab-accounts")
	}

	@MainActor
	func testTheIncomeQuestionAndANameClashBlockTheCategoryStep() {
		let app = openYnabSheet()
		goToAccounts(app)
		app.buttons["ynab.acceptSuggested"].click()
		element(app, "ynab.account.0.type").click()
		app.menuItems["Checking"].click()
		XCTAssertTrue(app.buttons["ynab.continue"].waitForEnabled())
		app.buttons["ynab.continue"].click()

		XCTAssertTrue(element(app, "ynab.incomeQuestion").waitForExistence(timeout: 5))
		XCTAssertTrue(app.buttons["ynab.continue"].waitForReady())
		XCTAssertFalse(app.buttons["ynab.continue"].isEnabled, "the income question has no default")
		element(app, "ynab.income").click()
		app.menuItems["Everyday › Paycheck"].click()
		XCTAssertTrue(app.buttons["ynab.continue"].waitForEnabled())

		let group = element(app, "ynab.incomeGroup")
		group.click()
		group.typeKey("a", modifierFlags: .command)
		group.typeText("Everyday")
		XCTAssertTrue(element(app, "ynab.blocker.names").waitForExistence(timeout: 5))
		XCTAssertTrue(app.buttons["ynab.continue"].waitForDisabled())
		group.click()
		group.typeKey("a", modifierFlags: .command)
		group.typeText("Pay")
		XCTAssertTrue(app.buttons["ynab.continue"].waitForEnabled())
		attachScreenshot(of: app, named: "ynab-categories")
	}

	@MainActor
	func testTheReviewShowsThePlanAndCreateMakesTheBudget() {
		let app = openYnabSheet()
		goToAccounts(app)
		app.buttons["ynab.acceptSuggested"].click()
		element(app, "ynab.account.0.type").click()
		app.menuItems["Checking"].click()
		XCTAssertTrue(app.buttons["ynab.continue"].waitForEnabled())
		app.buttons["ynab.continue"].click()
		XCTAssertTrue(element(app, "ynab.incomeQuestion").waitForExistence(timeout: 5))
		element(app, "ynab.income").click()
		app.menuItems["None of these is income"].click()
		XCTAssertTrue(app.buttons["ynab.continue"].waitForEnabled())
		app.buttons["ynab.continue"].click()

		XCTAssertTrue(element(app, "ynab.plan").waitForExistence(timeout: 5))
		XCTAssertTrue(app.staticTexts["6 rows will be imported."].exists)
		XCTAssertTrue(element(app, "ynab.losses").exists)
		attachScreenshot(of: app, named: "ynab-review")
		XCTAssertTrue(app.buttons["ynab.create"].waitForEnabled())
		app.buttons["ynab.create"].click()
		XCTAssertTrue(element(app, "sheet.ynabImport").waitForDisappearance())
	}

	@MainActor
	private func goToAccounts(_ app: XCUIApplication) {
		XCTAssertTrue(app.buttons["ynab.continue"].waitForEnabled())
		app.buttons["ynab.continue"].click()
		XCTAssertTrue(element(app, "ynab.account.0.type").waitForExistence(timeout: 5))
	}

	@MainActor
	private func chooseUSD(_ app: XCUIApplication) {
		element(app, "ynab.currency").click()
		app.menuItems["US Dollar (USD)"].click()
	}

	@MainActor
	private func openYnabSheet(choosingCurrency: Bool = true) -> XCUIApplication {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.buttons["envelope.groceries.budgeted"].waitForExistence(timeout: 10))
		app.menuBars.menuBarItems["File"].click()
		app.menuItems["Import from YNAB…"].click()
		XCTAssertTrue(element(app, "sheet.ynabImport").waitForExistence(timeout: 5))
		if choosingCurrency { chooseUSD(app) }
		return app
	}
}

extension XCUIElement {
	/// The Continue button says "ready" once the preview on screen answers every change made so far.
	func waitForReady(timeout: TimeInterval = 5) -> Bool {
		let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'ready'"), object: self)
		return XCTWaiter().wait(for: [ready], timeout: timeout) == .completed
	}

	func waitForDisabled(timeout: TimeInterval = 5) -> Bool {
		let disabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND isEnabled == false"), object: self)
		return XCTWaiter().wait(for: [disabled], timeout: timeout) == .completed
	}
}
