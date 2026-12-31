import XCTest

/// Importing a CSV from another app against the stub: the column mapper, the
/// account step with a created account's type, the category step with the
/// "Imported" group button, an off-budget account that loses its categories,
/// and a transfer pair (D86 phase 3, CSV-3 to CSV-10).
final class CsvImportJourneyTests: XCTestCase {
	override func setUp() {
		continueAfterFailure = false
	}

	private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
		app.descendants(matching: .any)[id]
	}

	/// A SwiftUI `Text` reaches XCUITest as its value on macOS, and a control as its label.
	private func text(of element: XCUIElement) -> String {
		element.label.isEmpty ? element.value as? String ?? "" : element.label
	}

	@MainActor
	func testTheFileMenuOffersTheCsvEntries() {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.buttons["envelope.groceries.budgeted"].waitForExistence(timeout: 10))
		XCTAssertTrue(app.fileMenuItem("Import", "CSV from Another App…").isEnabled)
		XCTAssertTrue(app.menuItems["Saved CSV Mappings…"].isEnabled)
		app.typeKey(.escape, modifierFlags: [])
	}

	@MainActor
	func testTheMapperShowsTheProposalAndContinues() {
		let app = openCsvSheet()
		XCTAssertTrue(element(app, "csv.proposal").waitForExistence(timeout: 5), "a proposal is shown and never applied until Continue")
		XCTAssertTrue(element(app, "csv.preview").waitForExistence(timeout: 5))
		XCTAssertTrue(app.staticTexts["Every date in this file is written year, month, day."].exists)
		XCTAssertTrue(app.buttons["csv.continue"].waitForEnabled())
		attachScreenshot(of: app, named: "csv-mapper")
	}

	@MainActor
	func testAYnabRegisterOffersTheYnabImportInstead() {
		let app = XCUIApplication.veritas(stub: "open", ["-VeritasStubYnabRegister", "YES"])
		XCTAssertTrue(app.buttons["envelope.groceries.budgeted"].waitForExistence(timeout: 10))
		app.fileMenuItem("Import", "CSV from Another App…").click()
		XCTAssertTrue(element(app, "sheet.csvImport").waitForExistence(timeout: 5))
		XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "This is a YNAB register", "This is a YNAB register")).firstMatch.waitForExistence(timeout: 5))
		let instead = app.buttons["csv.importFromYnab"]
		XCTAssertTrue(instead.exists)
		instead.click()
		XCTAssertTrue(element(app, "sheet.csvImport").waitForDisappearance(), "the CSV sheet closes")
		XCTAssertTrue(element(app, "sheet.ynabImport").waitForExistence(timeout: 5), "and the YNAB import opens in its place")
		attachScreenshot(of: app, named: "csv-ynab-instead")
	}

	@MainActor
	func testCancellingTheMapperLeavesTheBudgetAlone() {
		let app = openCsvSheet()
		app.buttons["csv.cancel"].click()
		XCTAssertTrue(element(app, "sheet.csvImport").waitForDisappearance())
	}

	@MainActor
	func testEscapeLeavesTheAccountStep() {
		let app = openCsvSheet()
		XCTAssertTrue(app.buttons["csv.continue"].waitForEnabled())
		app.buttons["csv.continue"].click()
		XCTAssertTrue(element(app, "csv.account.0").waitForExistence(timeout: 5))
		app.typeKey(.escape, modifierFlags: [])
		XCTAssertTrue(element(app, "sheet.csvImport").waitForDisappearance())
	}

	@MainActor
	func testTheAccountStepNeedsAChoiceAndAnAccountTypeWithNoDefault() {
		let app = openCsvSheet()
		XCTAssertTrue(app.buttons["csv.continue"].waitForEnabled())
		app.buttons["csv.continue"].click()
		XCTAssertTrue(element(app, "csv.account.0").waitForExistence(timeout: 5))
		XCTAssertFalse(app.buttons["csv.next"].isEnabled, "every account starts as Not imported")

		element(app, "csv.account.0").click()
		app.menuItems["Use Checking"].click()
		element(app, "csv.account.1").click()
		app.menuItems["Create new account…"].click()
		XCTAssertTrue(element(app, "csv.account.1.type").waitForExistence(timeout: 5))
		XCTAssertFalse(app.buttons["csv.next"].isEnabled, "a new account needs a type")

		element(app, "csv.account.1.type").click()
		app.menuItems["Brokerage"].click()
		XCTAssertTrue(app.buttons["csv.next"].waitForEnabled())
		attachScreenshot(of: app, named: "csv-accounts")
	}

	@MainActor
	func testAnOffBudgetAccountLeavesTheCategoriesOffAndTheCountsSaySo() {
		let app = openCsvSheet()
		chooseAccounts(app)
		app.buttons["csv.next"].click()
		XCTAssertTrue(element(app, "csv.createRemaining").waitForExistence(timeout: 5))
		XCTAssertTrue(
			text(of: element(app, "csv.category.Interest.counts")).contains("1 off budget"),
			"the line says how many of its rows go into an off-budget account"
		)
		app.buttons["csv.createRemaining"].click()
		XCTAssertTrue(app.buttons["csv.next"].waitForEnabled(), "every created category has a group now")
		app.buttons["csv.next"].click()

		XCTAssertTrue(element(app, "csv.plan").waitForExistence(timeout: 5))
		XCTAssertTrue(app.staticTexts["This file has 5 rows, and we'll add all 5."].exists)
		XCTAssertTrue(element(app, "csv.losses").waitForExistence(timeout: 5))
		XCTAssertTrue(
			app.staticTexts["1 row goes into Joint Savings, which is off budget and doesn't use categories. Its category was left off."].exists
		)
		XCTAssertFalse(app.staticTexts["1 category will be created."].exists, "Interest has no row in an on-budget account")
		XCTAssertTrue(app.staticTexts["Adds 5 transactions."].exists)
		attachScreenshot(of: app, named: "csv-review")
	}

	@MainActor
	func testImportingOffersTheTransferPairAndLinksItOnlyOnAClick() {
		let app = openCsvSheet()
		chooseAccounts(app)
		app.buttons["csv.next"].click()
		XCTAssertTrue(element(app, "csv.createRemaining").waitForExistence(timeout: 5))
		app.buttons["csv.createRemaining"].click()
		XCTAssertTrue(app.buttons["csv.next"].waitForEnabled())
		app.buttons["csv.next"].click()
		XCTAssertTrue(app.buttons["csv.apply"].waitForEnabled())
		app.buttons["csv.apply"].click()

		XCTAssertTrue(element(app, "csv.pair.0").waitForExistence(timeout: 5))
		XCTAssertEqual(text(of: element(app, "csv.pairs.found")), "We found 1 pair. If you check it, it becomes a single move between two accounts.")
		XCTAssertFalse(app.buttons["csv.pairs.make"].isEnabled, "nothing is ticked for the user")
		attachScreenshot(of: app, named: "csv-pairs")
		app.buttons["csv.pair.0.make"].click()
		XCTAssertTrue(element(app, "sheet.csvImport").waitForDisappearance())
	}

	@MainActor
	func testLeavingThePairsAloneClosesTheSheet() {
		let app = openCsvSheet()
		chooseAccounts(app)
		app.buttons["csv.next"].click()
		XCTAssertTrue(element(app, "csv.createRemaining").waitForExistence(timeout: 5))
		app.buttons["csv.createRemaining"].click()
		XCTAssertTrue(app.buttons["csv.next"].waitForEnabled())
		app.buttons["csv.next"].click()
		XCTAssertTrue(app.buttons["csv.apply"].waitForEnabled())
		app.buttons["csv.apply"].click()
		XCTAssertTrue(app.buttons["csv.pairs.leave"].waitForExistence(timeout: 5))
		app.buttons["csv.pairs.leave"].click()
		XCTAssertTrue(element(app, "sheet.csvImport").waitForDisappearance())
	}

	@MainActor
	private func chooseAccounts(_ app: XCUIApplication) {
		XCTAssertTrue(app.buttons["csv.continue"].waitForEnabled())
		app.buttons["csv.continue"].click()
		XCTAssertTrue(element(app, "csv.account.0").waitForExistence(timeout: 5))
		element(app, "csv.account.0").click()
		app.menuItems["Use Checking"].click()
		element(app, "csv.account.1").click()
		app.menuItems["Create new account…"].click()
		XCTAssertTrue(element(app, "csv.account.1.type").waitForExistence(timeout: 5))
		element(app, "csv.account.1.type").click()
		app.menuItems["Brokerage"].click()
		XCTAssertTrue(app.buttons["csv.next"].waitForEnabled())
	}

	/// With no budget open nothing is made until the save step, so Cancel goes back to the first screen.
	@MainActor
	func testCancellingACsvFromTheFirstScreenMakesNoBudget() {
		let app = XCUIApplication.veritas(stub: "empty")
		app.startBudget(from: "importAppCsv")
		XCTAssertTrue(element(app, "sheet.csvImport").waitForExistence(timeout: 5))
		app.buttons["csv.cancel"].click()
		XCTAssertTrue(element(app, "sheet.csvImport").waitForDisappearance())
		XCTAssertTrue(app.screen("importFrom").waitForExistence(timeout: 5))
		XCTAssertFalse(app.buttons["onboarding.save"].exists)
	}

	@MainActor
	private func openCsvSheet() -> XCUIApplication {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.buttons["envelope.groceries.budgeted"].waitForExistence(timeout: 10))
		app.fileMenuItem("Import", "CSV from Another App…").click()
		XCTAssertTrue(element(app, "sheet.csvImport").waitForExistence(timeout: 5))
		return app
	}
}

extension XCUIElement {
	func waitForEnabled(timeout: TimeInterval = 5) -> Bool {
		let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND isEnabled == true"), object: self)
		return XCTWaiter().wait(for: [enabled], timeout: timeout) == .completed
	}
}
