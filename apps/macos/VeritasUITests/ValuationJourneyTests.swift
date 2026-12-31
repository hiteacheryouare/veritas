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
		let amount = sheet.textFields["updateValue.amount"]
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
		let amount = sheet.textFields["updateValue.amount"]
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
		app.sidebar("accounts").click()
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
	func testAStatementImportShowsItsCashLegsAndValueAndSavesBoth() {
		// VAL-10.5: the stub's statement has two cash legs and a value on Oct 31.
		let app = openBrokerage()
		app.menuBars.menuBarItems["Transactions"].click()
		app.menuItems["Import Bank File…"].click()
		let sheet = app.descendants(matching: .any)["sheet.import"]
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		XCTAssertTrue(sheet.staticTexts["Value on Oct 31, 2026"].waitForExistence(timeout: 5))
		XCTAssertTrue(sheet.staticTexts["Money in minus money out is 300.00 on the statement, and 0.00 for the transfers already recorded in this account on those dates."].exists)
		XCTAssertTrue(sheet.staticTexts["3 entries inside the account were not imported."].exists)
		XCTAssertTrue(sheet.descendants(matching: .any)["import.row.0"].exists)
		XCTAssertTrue(sheet.descendants(matching: .any)["import.row.1"].exists)
		let amount = sheet.textFields["import.value.amount"]
		amount.click()
		amount.typeKey("a", modifierFlags: .command)
		amount.typeText("35600")
		attachScreenshot(of: app, named: "statement-import-review")
		app.buttons["import.apply"].click()
		XCTAssertTrue(sheet.waitForDisappearance())
		let values = app.descendants(matching: .any)["register.values"]
		XCTAssertTrue(values.staticTexts["Updated Oct 31"].waitForExistence(timeout: 5), "the reviewed value is saved with the rows")
	}

	@MainActor
	func testMovingMoreThanTheValueOutAsksForTheValueAfterIt() {
		// VAL-8.4: Brokerage was last stated at 31,800.00.
		let app = openBrokerage()
		app.menuButtons["register.more"].click()
		app.menuItems["Move Money"].click()
		let sheet = app.descendants(matching: .any)["sheet.moveMoney"]
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		sheet.popUpButtons["moveMoney.to"].click()
		app.menuItems.matching(NSPredicate(format: "title BEGINSWITH 'Checking'")).firstMatch.click()
		let amount = sheet.textFields["moveMoney.amount"]
		amount.click()
		amount.typeKey("a", modifierFlags: .command)
		amount.typeText("40000\t")
		// LN-17 (03546e968): money coming into the budget from Brokerage asks what it's for first.
		let saving = sheet.radioButtons["Savings or investments"]
		XCTAssertTrue(waitUntil(timeout: 15) { saving.exists }, "the move is previewed and asks what it's for")
		sheet.buttons["moveMoney.save"].click()
		let stopped = app.descendants(matching: .any)["save.stopped"]
		XCTAssertTrue(stopped.waitForExistence(timeout: 10), "money coming into the budget asks where it's from")
		XCTAssertTrue(app.text(of: stopped).contains("Choose where this money is from."))
		saving.click()
		sheet.popUpButtons["purpose.envelope"].click()
		app.menuItems["Investments"].click()
		XCTAssertTrue(waitUntil(timeout: 15) { sheet.popUpButtons["purpose.envelope"].value as? String == "Investments" && sheet.buttons["moveMoney.save"].isEnabled })
		sheet.buttons["moveMoney.save"].click()
		XCTAssertTrue(sheet.waitForDisappearance())

		let prompt = app.takeoverConfirm
		XCTAssertTrue(prompt.waitForExistence(timeout: 5))
		XCTAssertTrue(prompt.staticTexts["This leaves Brokerage below 0. What is it worth after this move? Enter 0 if it's gone."].exists)
		XCTAssertEqual(prompt.buttons["valueBelowZero.update"].label, "Update Value…")
		XCTAssertEqual(prompt.buttons["valueBelowZero.continue"].label, "Continue")
		attachScreenshot(of: app, named: "value-below-zero")
		prompt.buttons["valueBelowZero.update"].click()
		let update = app.descendants(matching: .any)["sheet.updateValue"]
		XCTAssertTrue(update.waitForExistence(timeout: 5))
		XCTAssertTrue(update.staticTexts["Update value: Brokerage"].exists)
		app.typeKey(.escape, modifierFlags: [])
	}

	/// VAL-12.6: a valued account's difference is fixed with Update Value, so
	/// Reconcile offers that and never the adjustment the core refuses.
	@MainActor
	func testReconcilingAValuedAccountOffersUpdateValue() {
		let app = openBrokerage()
		app.menuButtons["register.more"].click()
		app.menuItems["Reconcile"].click()
		let bar = app.descendants(matching: .any)["reconcile.bar"]
		XCTAssertTrue(bar.waitForExistence(timeout: 5))
		let statement = bar.textFields["reconcile.statement"]
		statement.click()
		statement.typeKey("a", modifierFlags: .command)
		statement.typeText("1\r")
		XCTAssertTrue(bar.descendants(matching: .any)["reconcile.difference"].waitForExistence(timeout: 5))
		XCTAssertFalse(bar.buttons["reconcile.adjust"].exists, "no adjustment on a valued account")
		XCTAssertTrue(bar.staticTexts["reconcile.valueHint"].exists, "the bar says uncleared transactions can still leave a difference")
		bar.buttons["reconcile.updateValue"].click()
		XCTAssertTrue(app.descendants(matching: .any)["sheet.updateValue"].waitForExistence(timeout: 5))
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
