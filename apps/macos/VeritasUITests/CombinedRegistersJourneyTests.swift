import XCTest

/// All accounts, On budget and Off budget against the stub, and Make Transfer across two accounts.
final class CombinedRegistersJourneyTests: XCTestCase {
	override func setUp() {
		continueAfterFailure = false
	}

	@MainActor
	func testTwoLegsInDifferentAccountsLinkAsATransferFromAllAccounts() {
		let app = openAllAccounts()
		addLeg(app, deposit: false, account: nil)
		addLeg(app, deposit: true, account: "Brokerage")

		let checkingLeg = rows(app, account: "Checking", payee: "Cash move").firstMatch
		let brokerageLeg = rows(app, account: "Brokerage", payee: "Cash move").firstMatch
		XCTAssertTrue(checkingLeg.waitForExistence(timeout: 5), "the withdrawal landed in Checking")
		XCTAssertTrue(brokerageLeg.waitForExistence(timeout: 5), "the deposit landed in Brokerage")
		XCTAssertEqual(rows(app, payee: "Cash move").count, 2)

		let makeTransfer = app.menuBars.menus["Transactions"].menuItems["Make Transfer"]
		checkingLeg.click()
		XCTAssertFalse(makeTransfer.isEnabled, "one row is not a pair")
		XCUIElement.perform(withKeyModifiers: .command) { brokerageLeg.click() }
		XCTAssertTrue(waitUntil { makeTransfer.isEnabled }, "two legs in different accounts that cancel")

		app.menuBars.menuBarItems["Transactions"].click()
		makeTransfer.click()
		XCTAssertTrue(
			rows(app, account: "Checking", payee: "→ To Brokerage").firstMatch.waitForExistence(timeout: 5),
			"the withdrawal now names Brokerage"
		)
		XCTAssertTrue(
			rows(app, account: "Brokerage", payee: "← From Checking").firstMatch.waitForExistence(timeout: 5),
			"the deposit now names Checking"
		)
		XCTAssertEqual(rows(app, payee: "Cash move").count, 0, "Make Transfer rewrites the payees")
		XCTAssertTrue(waitUntil { !makeTransfer.isEnabled }, "a linked pair isn't offered again")
		attachScreenshot(of: app, named: "all-accounts-linked")
	}

	@MainActor
	func testTheCombinedRegistersShowAnAccountColumnAndTheirOwnAccounts() {
		let app = openAllAccounts()
		XCTAssertTrue(rows(app, account: "Checking").firstMatch.waitForExistence(timeout: 5), "All accounts lists an on-budget account's rows")
		XCTAssertTrue(rows(app, account: "Brokerage").firstMatch.waitForExistence(timeout: 5), "All accounts lists an off-budget account's rows")

		app.sidebar("combined.onBudget").click()
		XCTAssertTrue(waitUntil { self.rows(app, account: "Checking").count > 0 && self.rows(app, account: "Brokerage").count == 0 }, "On budget lists Checking and leaves Brokerage out")

		app.sidebar("combined.offBudget").click()
		XCTAssertTrue(waitUntil { self.rows(app, account: "Brokerage").count > 0 && self.rows(app, account: "Checking").count == 0 }, "Off budget lists Brokerage and leaves Checking out")
		attachScreenshot(of: app, named: "off-budget-register")
	}

	/// Register rows read "date, account, payee, ..." in a combined register, so the account and payee are matched in that order.
	private func rows(_ app: XCUIApplication, account: String? = nil, payee: String? = nil) -> XCUIElementQuery {
		var needle = ", "
		if let account { needle += "\(account), " }
		if let payee { needle += "\(payee), " }
		return app.tables["register.table"].descendants(matching: .any)
			.matching(NSPredicate(format: "identifier BEGINSWITH 'register.row.' AND label CONTAINS %@", needle))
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
