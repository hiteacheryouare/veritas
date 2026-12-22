import XCTest

/// Importing a bank file into the selected account, against the stub (D86, IMP-1 to IMP-6).
final class ImportJourneyTests: XCTestCase {
	override func setUp() {
		continueAfterFailure = false
	}

	@MainActor
	func testTheImportMenuItemNeedsAnAccount() {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.buttons["envelope.groceries.budgeted"].waitForExistence(timeout: 10))
		app.menuBars.menuBarItems["Transactions"].click()
		XCTAssertFalse(app.menuItems["Import Bank File…"].isEnabled, "no account is selected on the budget screen")
		app.typeKey(.escape, modifierFlags: [])
	}

	@MainActor
	func testReviewingAFileShowsNewRowsAndLeavesMatchedOnesOut() {
		let app = openImportSheet()
		XCTAssertTrue(app.descendants(matching: .any)["import.row.0"].exists)
		XCTAssertTrue(app.descendants(matching: .any)["import.row.2"].exists, "the matched row is listed")
		XCTAssertEqual(summary(app), "Adds 2 transactions. 1 row matches an entry you made and is left out.", "a matched row is left out until you link it")
		XCTAssertTrue(app.buttons["import.apply"].isEnabled)
		attachScreenshot(of: app, named: "import-review")
	}

	@MainActor
	func testLinkingAMatchedRowChangesTheSummary() {
		let app = openImportSheet()
		let choice = app.descendants(matching: .any)["import.choice.2"]
		XCTAssertTrue(choice.waitForExistence(timeout: 5))
		choice.radioButtons["Link to your entry"].click()
		let linked = "Adds 2 transactions. Links 1 to a transaction you entered."
		let shown = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in self.summary(app) == linked }, object: nil)
		XCTAssertEqual(XCTWaiter().wait(for: [shown], timeout: 5), .completed, summary(app))
		attachScreenshot(of: app, named: "import-linked")
	}

	private func summary(_ app: XCUIApplication) -> String {
		app.staticTexts["import.summary"].value as? String ?? ""
	}

	@MainActor
	func testApplyingClosesTheSheet() {
		let app = openImportSheet()
		app.buttons["import.apply"].click()
		XCTAssertTrue(app.descendants(matching: .any)["sheet.import"].waitForDisappearance())
	}

	@MainActor
	func testCancelLeavesTheRegisterAlone() {
		let app = openImportSheet()
		app.buttons["import.cancel"].click()
		XCTAssertTrue(app.descendants(matching: .any)["sheet.import"].waitForDisappearance())
		XCTAssertTrue(app.screen("register").exists)
	}

	@MainActor
	private func openImportSheet() -> XCUIApplication {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.buttons["envelope.groceries.budgeted"].waitForExistence(timeout: 10))
		app.sidebar("account.checking").click()
		XCTAssertTrue(app.screen("register").waitForExistence(timeout: 5))
		app.menuBars.menuBarItems["Transactions"].click()
		app.menuItems["Import Bank File…"].click()
		XCTAssertTrue(app.descendants(matching: .any)["sheet.import"].waitForExistence(timeout: 5))
		return app
	}
}
