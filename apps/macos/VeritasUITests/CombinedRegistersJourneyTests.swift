import XCTest

/// All accounts, On budget and Off budget against the stub, and Mark as Move Money across two accounts.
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

		checkingLeg.click()
		XCTAssertTrue(checkingLeg.isSelected, "the click selected the withdrawal")
		XCTAssertTrue(makeTransferBecomes(false, in: app), "one row is not a pair")
		XCUIElement.perform(withKeyModifiers: .command) { brokerageLeg.click() }
		XCTAssertTrue(brokerageLeg.isSelected, "the ⌘-click added the deposit")
		XCTAssertTrue(checkingLeg.isSelected, "and kept the withdrawal")
		XCTAssertTrue(makeTransferBecomes(true, in: app), "two legs in different accounts that cancel")

		app.menuBars.menuBarItems["Transactions"].click()
		app.menuBars.menuBarItems["Transactions"].menus.menuItems["Mark as Move Money"].click()
		XCTAssertTrue(
			rows(app, account: "Checking", payee: "→ To Brokerage").firstMatch.waitForExistence(timeout: 5),
			"the withdrawal now names Brokerage"
		)
		XCTAssertTrue(
			rows(app, account: "Brokerage", payee: "← From Checking").firstMatch.waitForExistence(timeout: 5),
			"the deposit now names Checking"
		)
		XCTAssertEqual(rows(app, payee: "Cash move").count, 0, "Mark as Move Money rewrites the payees")
		XCTAssertTrue(makeTransferBecomes(false, in: app), "a linked pair isn't offered again")
		attachScreenshot(of: app, named: "all-accounts-linked")
	}

	@MainActor
	func testTheCombinedRegistersShowAnAccountColumnAndTheirOwnAccounts() {
		let app = openAllAccounts()
		// Rows dated today sort first. The stub's own Brokerage row is its 2023 starting balance, past the first page.
		addLeg(app, deposit: false, account: nil)
		addLeg(app, deposit: true, account: "Brokerage")
		let checking = rows(app, account: "Checking", payee: "Cash move")
		let brokerage = rows(app, account: "Brokerage", payee: "Cash move")
		XCTAssertTrue(waitUntil { checking.count == 1 && brokerage.count == 1 }, "All accounts lists both accounts' rows")
		let graph = app.descendants(matching: .any)["register.graph"]
		XCTAssertTrue(graph.waitForExistence(timeout: 5), "All accounts charts its balance (ST-12.8)")

		app.sidebar("combined.onBudget").click()
		XCTAssertTrue(waitUntil { checking.count == 1 && brokerage.count == 0 }, "On budget keeps Checking's row and drops Brokerage's")
		XCTAssertTrue(graph.waitForExistence(timeout: 5), "On budget charts its balance")

		app.sidebar("combined.offBudget").click()
		XCTAssertTrue(waitUntil { checking.count == 0 && brokerage.count == 1 }, "Off budget brings Brokerage's row back and drops Checking's")
		XCTAssertTrue(graph.waitForExistence(timeout: 5), "Off budget charts its balance")
		attachScreenshot(of: app, named: "off-budget-register")
	}

	/// A closed menu's items report their last validated state, so the menu is opened to read it.
	private func makeTransferIsEnabled(in app: XCUIApplication) -> Bool {
		let transactions = app.menuBars.menuBarItems["Transactions"]
		transactions.click()
		let item = transactions.menus.menuItems["Mark as Move Money"]
		let enabled = item.waitForExistence(timeout: 2) && item.isEnabled
		app.typeKey(.escape, modifierFlags: [])
		return enabled
	}

	private func makeTransferBecomes(_ enabled: Bool, in app: XCUIApplication) -> Bool {
		let deadline = Date().addingTimeInterval(5)
		repeat {
			if makeTransferIsEnabled(in: app) == enabled { return true }
			Thread.sleep(forTimeInterval: 0.3)
		} while Date() < deadline
		return false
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
