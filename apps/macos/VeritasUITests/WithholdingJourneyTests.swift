import XCTest

/// Assign withholding against the stub (docs/finance/to-budget.md TB-12): a
/// gross paycheck added in the register offers its withholding on a sheet.
final class WithholdingJourneyTests: XCTestCase {
	override func setUp() {
		continueAfterFailure = false
	}

	@MainActor
	func testAddingAGrossPaycheckOffersItsWithholdingAndAssignIsOneUndoableStep() {
		let app = openChecking()
		let sheet = addGrossPaycheck(in: app)

		let offer = app.descendants(matching: .any)["sheet.withholding"]
		XCTAssertTrue(offer.waitForExistence(timeout: 10), "the offer follows the editor")
		XCTAssertTrue(sheet.waitForDisappearance(), "the paycheck is saved first and its editor has gone")
		XCTAssertEqual(offer.staticTexts["withholding.title"].value as? String, "Assign $1,656.00 of withholding to 2 envelopes?")
		XCTAssertTrue(offer.descendants(matching: .any)["withholding.row.savingsfund"].exists)
		XCTAssertTrue(offer.descendants(matching: .any)["withholding.row.investing"].exists)
		XCTAssertEqual(offer.staticTexts["withholding.toBudgetAfter"].value as? String, "To Budget will be $4,753.40")
		XCTAssertFalse(offer.staticTexts["withholding.notice"].exists)
		XCTAssertTrue(offer.buttons["withholding.assign"].exists)
		XCTAssertTrue(offer.buttons["withholding.notNow"].exists)
		attachScreenshot(of: app, named: "withholding-offer")

		offer.buttons["withholding.assign"].click()
		XCTAssertTrue(offer.waitForDisappearance())
		let result = app.staticTexts["Assigned $1,656.00 to 2 envelopes"]
		XCTAssertTrue(result.waitForExistence(timeout: 5), "the result line says what was written")
		attachScreenshot(of: app, named: "withholding-assigned")

		app.buttons["withholdingUndo"].click()
		XCTAssertTrue(result.waitForDisappearance())
	}

	@MainActor
	func testTheOfferAlsoFollowsAPaycheckAddedFromTheRegisterButton() {
		let app = openChecking()
		let sheet = addGrossPaycheck(in: app, opening: { $0.buttons["register.add"].click() })
		let offer = app.descendants(matching: .any)["sheet.withholding"]
		XCTAssertTrue(offer.waitForExistence(timeout: 10), "the register's sheet hands over to the offer when it closes")
		XCTAssertTrue(sheet.waitForDisappearance())
		offer.buttons["withholding.notNow"].click()
		XCTAssertTrue(offer.waitForDisappearance())
	}

	@MainActor
	func testNotNowWritesNothing() {
		let app = openChecking()
		_ = addGrossPaycheck(in: app)
		let offer = app.descendants(matching: .any)["sheet.withholding"]
		XCTAssertTrue(offer.waitForExistence(timeout: 10))
		offer.buttons["withholding.notNow"].click()
		XCTAssertTrue(offer.waitForDisappearance())
		XCTAssertFalse(app.staticTexts["Assigned $1,656.00 to 2 envelopes"].exists)
	}

	@MainActor
	func testANewcomerSeesTheOfferExplainItself() {
		let app = openChecking(["-experienceLevel", "new"])
		_ = addGrossPaycheck(in: app)
		let offer = app.descendants(matching: .any)["sheet.withholding"]
		XCTAssertTrue(offer.waitForExistence(timeout: 10))
		XCTAssertTrue(offer.descendants(matching: .any)["explainer"].firstMatch.exists, "a sheet the window presents explains itself too")
	}

	@MainActor
	func testAPlainTransactionOffersNothing() {
		let app = openChecking()
		app.typeKey("n", modifierFlags: .command)
		let sheet = app.descendants(matching: .any)["sheet.transaction"]
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		sheet.textFields["transaction.payee"].typeText("Hardware Barn")
		let entry = sheet.textFields["amountField"]
		entry.click()
		entry.typeKey("a", modifierFlags: .command)
		entry.typeText("100.00")
		sheet.buttons["transaction.save"].click()
		XCTAssertTrue(sheet.waitForDisappearance())
		XCTAssertFalse(app.descendants(matching: .any)["sheet.withholding"].waitForExistence(timeout: 2))
	}

	/// A deposit of $2,344.00 split into $4,000.00 of Paycheck and two
	/// withholding lines, Savings $1,000.00 and Investments $656.00.
	@MainActor
	private func addGrossPaycheck(in app: XCUIApplication, opening: (XCUIApplication) -> Void = { $0.typeKey("n", modifierFlags: .command) }) -> XCUIElement {
		opening(app)
		let sheet = app.descendants(matching: .any)["sheet.transaction"]
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		sheet.textFields["transaction.payee"].typeText("Employer")
		sheet.radioButtons["Deposit"].click()
		let total = sheet.textFields.matching(identifier: "amountField").firstMatch
		total.click()
		total.typeKey("a", modifierFlags: .command)
		total.typeText("2344.00")
		sheet.buttons["transaction.split"].click()
		sheet.buttons["transaction.split"].click()
		let lines = sheet.descendants(matching: .any)["transaction.splits"]
		XCTAssertTrue(lines.waitForExistence(timeout: 5))
		let amounts = sheet.textFields.matching(identifier: "amountField")
		let pickers = lines.popUpButtons
		XCTAssertEqual(pickers.count, 3, "one envelope picker for each line")
		for (index, line) in [("Paycheck", "4000.00"), ("Savings", "-1000.00"), ("Investments", "-656.00")].enumerated() {
			pickers.element(boundBy: index).click()
			app.menuItems[line.0].click()
			let field = amounts.element(boundBy: index + 1)
			field.click()
			field.typeKey("a", modifierFlags: .command)
			field.typeText(line.1)
		}
		sheet.buttons["transaction.save"].click()
		return sheet
	}

	@MainActor
	private func openChecking(_ arguments: [String] = []) -> XCUIApplication {
		let app = XCUIApplication.veritas(stub: "open", arguments)
		XCTAssertTrue(app.buttons["envelope.groceries.budgeted"].waitForExistence(timeout: 10))
		app.sidebar("account.checking").click()
		XCTAssertTrue(app.screen("register").waitForExistence(timeout: 5))
		return app
	}
}
