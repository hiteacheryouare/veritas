import XCTest

/// All accounts, On budget and Off budget against the stub, and Make Transfer across two accounts.
final class CombinedRegistersJourneyTests: XCTestCase {
	override func setUp() {
		continueAfterFailure = false
	}

	@MainActor
	func testTwoLegsInDifferentAccountsLinkAsATransferFromAllAccounts() {
		let app = openAllAccounts()
		let table = app.tables["register.table"]

		addLeg(app, deposit: false, account: nil)
		addLeg(app, deposit: true, account: "Brokerage")

		let search = app.textFields["register.search"]
		search.click()
		search.typeText("Cash move\r")
		let count = app.descendants(matching: .any)["register.count"]
		XCTAssertTrue(waitUntil { self.text(count) == "2 transactions" }, text(count))

		let legs = table.staticTexts.matching(identifier: "Cash move")
		legs.element(boundBy: 0).click()
		XCTAssertFalse(app.menuBars.menuItems["Make Transfer"].isEnabled, "one row is not a pair")
		let second = legs.element(boundBy: 1)
		XCUIElement.perform(withKeyModifiers: .command) { second.click() }
		XCTAssertTrue(waitUntil { app.menuBars.menuItems["Make Transfer"].isEnabled }, "two legs in different accounts that cancel")

		second.rightClick()
		app.menuItems["Make Transfer"].click()
		XCTAssertTrue(table.staticTexts["→ To Brokerage"].waitForExistence(timeout: 5))
		XCTAssertTrue(table.staticTexts["← From Checking"].exists)
		attachScreenshot(of: app, named: "all-accounts-linked")
	}

	@MainActor
	func testTheCombinedRegistersShowAnAccountColumnAndTheirOwnAccounts() {
		let app = openAllAccounts()
		let table = app.tables["register.table"]
		XCTAssertTrue(table.staticTexts["Brokerage"].firstMatch.waitForExistence(timeout: 5), "All accounts lists an off-budget account's rows")

		app.sidebar("combined.onBudget").click()
		XCTAssertTrue(app.descendants(matching: .any)["register.title"].waitForExistence(timeout: 5))
		XCTAssertTrue(table.staticTexts["Checking"].firstMatch.waitForExistence(timeout: 5))
		XCTAssertFalse(table.staticTexts["Brokerage"].firstMatch.exists)

		app.sidebar("combined.offBudget").click()
		XCTAssertTrue(table.staticTexts["Brokerage"].firstMatch.waitForExistence(timeout: 5))
		XCTAssertFalse(table.staticTexts["Checking"].firstMatch.exists)
		attachScreenshot(of: app, named: "off-budget-register")
	}

	@MainActor
	private func openAllAccounts() -> XCUIApplication {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.buttons["envelope.groceries.budgeted"].waitForExistence(timeout: 10))
		app.sidebar("combined.all").click()
		XCTAssertTrue(app.screen("register").waitForExistence(timeout: 5))
		return app
	}

	/// A 40.00 "Cash move" through the Add transaction sheet. A `nil` account keeps the one the sheet starts on.
	@MainActor
	private func addLeg(_ app: XCUIApplication, deposit: Bool, account: String?) {
		app.typeKey("n", modifierFlags: .command)
		let sheet = app.descendants(matching: .any)["sheet.transaction"]
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		sheet.textFields["transaction.payee"].typeText("Cash move")
		if deposit { sheet.radioButtons["Deposit"].click() }
		let amount = sheet.textFields["amountField"]
		amount.click()
		amount.typeKey("a", modifierFlags: .command)
		amount.typeText("40.00")
		if let account {
			sheet.popUpButtons["transaction.account"].click()
			app.menuItems[account].click()
		}
		sheet.buttons["transaction.save"].click()
		XCTAssertTrue(sheet.waitForDisappearance())
	}

	private func text(_ element: XCUIElement) -> String {
		element.label.isEmpty ? (element.value as? String ?? "") : element.label
	}

	private func waitUntil(timeout: TimeInterval = 5, _ condition: @escaping () -> Bool) -> Bool {
		let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
		return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
	}
}
