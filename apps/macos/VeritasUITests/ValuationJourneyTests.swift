import XCTest

/// Update value and Update all values on the stub's Brokerage account, which
/// is monthly and last valued Aug 31 on the pinned day (docs/finance/valuations.md VAL-12.4).
final class ValuationJourneyTests: XCTestCase {
	override func setUp() {
		continueAfterFailure = false
	}

	@MainActor
	func testUpdateValueShowsThePiecesAndClearsTheBadge() {
		let app = openBrokerage()
		let values = app.descendants(matching: .any)["register.values"]
		XCTAssertTrue(values.waitForExistence(timeout: 5))
		XCTAssertTrue(values.staticTexts["Last updated Aug 31"].exists, "VAL-12.4: the badge names the last update")

		app.buttons["register.updateValue"].click()
		let sheet = app.descendants(matching: .any)["sheet.updateValue"]
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		XCTAssertTrue(sheet.staticTexts["Update value: Brokerage"].exists)
		let amount = sheet.textFields["amountField"]
		amount.click()
		amount.typeText("35000")
		let change = sheet.descendants(matching: .any)["updateValue.change"]
		XCTAssertTrue(change.waitForExistence(timeout: 5), "VAL-8.3: the change in value shows before saving")
		XCTAssertTrue(sheet.descendants(matching: .any)["updateValue.before"].exists)
		attachScreenshot(of: app, named: "update-value")
		sheet.buttons["updateValue.save"].click()

		XCTAssertTrue(waitUntil { !sheet.exists })
		XCTAssertTrue(waitUntil { !values.staticTexts["Last updated Aug 31"].exists }, "a value today clears the badge")
		XCTAssertTrue(values.staticTexts["Updated Nov 15"].waitForExistence(timeout: 5))
	}

	@MainActor
	func testAValueBelowZeroIsRefusedInTheSheet() {
		let app = openBrokerage()
		app.buttons["register.updateValue"].click()
		let sheet = app.descendants(matching: .any)["sheet.updateValue"]
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		let amount = sheet.textFields["amountField"]
		amount.click()
		amount.typeText("-5")
		sheet.buttons["updateValue.save"].click()
		XCTAssertTrue(sheet.staticTexts["A value can't be below 0."].waitForExistence(timeout: 5))
		app.typeKey(.escape, modifierFlags: [])
	}

	@MainActor
	func testValueHistoryListsValuesAndChangesTheCadence() {
		let app = openBrokerage()
		app.buttons["register.valueHistory"].click()
		let sheet = app.descendants(matching: .any)["sheet.valueHistory"]
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		XCTAssertTrue(sheet.descendants(matching: .any)["valueHistory.2026-08-31"].exists)
		XCTAssertTrue(sheet.descendants(matching: .any)["valueHistory.2026-06-30"].exists)
		attachScreenshot(of: app, named: "value-history")
		sheet.popUpButtons["valueHistory.cadence"].click()
		app.menuItems["Off"].click()
		sheet.buttons["Done"].click()
		let values = app.descendants(matching: .any)["register.values"]
		XCTAssertTrue(waitUntil { !values.staticTexts["Last updated Aug 31"].exists }, "VAL-12.1: off is never overdue")
	}

	@MainActor
	func testUpdateAllValuesSavesTheTypedRows() {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.buttons["envelope.groceries.budgeted"].waitForExistence(timeout: 10))
		app.typeKey("2", modifierFlags: .command)
		XCTAssertTrue(app.screen("accounts").waitForExistence(timeout: 5))
		let button = app.buttons["accounts.updateAllValues"]
		XCTAssertTrue(button.waitForExistence(timeout: 5), "VAL-12.4: offered while an account is overdue")
		button.click()
		let sheet = app.descendants(matching: .any)["sheet.updateValues"]
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		XCTAssertTrue(sheet.staticTexts["Update values"].exists)
		let row = sheet.descendants(matching: .any)["updateValues.row.brokerage"]
		XCTAssertTrue(row.waitForExistence(timeout: 5))
		let field = row.textFields.firstMatch
		field.click()
		field.typeText("35000")
		attachScreenshot(of: app, named: "update-all-values")
		sheet.buttons["updateValues.save"].click()
		XCTAssertTrue(waitUntil { !sheet.exists })
		XCTAssertTrue(waitUntil { !button.exists }, "nothing is overdue once it's saved")
	}

	@MainActor
	private func openBrokerage() -> XCUIApplication {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.buttons["envelope.groceries.budgeted"].waitForExistence(timeout: 10))
		app.sidebar("account.brokerage").click()
		XCTAssertTrue(app.screen("register").waitForExistence(timeout: 5))
		return app
	}

	private func waitUntil(timeout: TimeInterval = 5, _ condition: @escaping () -> Bool) -> Bool {
		let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
		return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
	}
}
