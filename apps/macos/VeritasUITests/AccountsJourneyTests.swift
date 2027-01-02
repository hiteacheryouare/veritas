import XCTest

/// Accounts against the stub (R-ACC-1 to R-ACC-5, R-XFER-2).
final class AccountsJourneyTests: XCTestCase {
	override func setUp() {
		continueAfterFailure = false
	}

	@MainActor
	func testTransfersReadAsToAndFromInTheRegister() {
		let app = openChecking()
		let table = app.tables["register.table"]
		XCTAssertTrue(table.staticTexts["→ To Savings"].waitForExistence(timeout: 5))
		XCTAssertTrue(table.staticTexts["← From Savings"].exists)
		XCTAssertFalse(table.staticTexts["Savings"].exists, "a transfer never reads as a bare payee")
		attachScreenshot(of: app, named: "register")
	}

	@MainActor
	func testHoveringTheBalanceGraphShowsThatDaysBalance() throws {
		let app = openChecking()
		let graph = app.descendants(matching: .any)["register.graph"]
		XCTAssertTrue(graph.waitForExistence(timeout: 5))
		let callout = app.descendants(matching: .any)["register.graph.callout"]
		XCTAssertFalse(callout.exists)
		graph.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).hover()
		XCTAssertTrue(callout.waitForExistence(timeout: 5), "hovering the line shows the day and its balance")
		let shown = text(callout)
		let day = try XCTUnwrap(shownDay(shown), "the day: \(shown)")
		XCTAssertNotNil(shown.range(of: #"\d{1,3}(,\d{3})*\.\d{2}"#, options: .regularExpression), "the balance: \(shown)")
		// ST-9.8 (0126a5030): All dates runs from Checking's first row, Sep 30, 2023, to the pinned Nov 15, 2026,
		// so 30% across is near September 2024.
		let range = try XCTUnwrap(shownDay("Jun 1, 2024"))...XCTUnwrap(shownDay("Dec 31, 2024"))
		XCTAssertTrue(range.contains(day), "30% across the graph is near September 2024: \(shown)")
		graph.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5)).hover()
		XCTAssertTrue(waitUntil { self.shownDay(self.text(callout)).map { $0 < day } ?? false }, "the callout follows the pointer to an earlier day: \(text(callout))")
		attachScreenshot(of: app, named: "register-graph-hover")
	}

	private func shownDay(_ text: String) -> Date? {
		guard let range = text.range(of: #"[A-Z][a-z]{2} \d{1,2}, \d{4}"#, options: .regularExpression) else { return nil }
		let formatter = DateFormatter()
		formatter.locale = Locale(identifier: "en_US_POSIX")
		formatter.dateFormat = "MMM d, yyyy"
		return formatter.date(from: String(text[range]))
	}

	@MainActor
	func testQuickEntryAccountPickerShowsTheSidebarsAccountTiles() {
		let app = openChecking()
		app.typeKey("n", modifierFlags: .command)
		let sheet = app.descendants(matching: .any)["sheet.transaction"]
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		sheet.popUpButtons["transaction.account"].click()
		attachScreenshot(of: app, named: "quick-entry-account-picker")
		app.typeKey(.escape, modifierFlags: [])
	}

	@MainActor
	func testTypingAHashInNotesSuggestsExistingTagsAndTabAcceptsOne() {
		let app = openChecking()
		app.typeKey("n", modifierFlags: .command)
		let sheet = app.descendants(matching: .any)["sheet.transaction"]
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		let notes = sheet.textFields["transaction.notes"]
		notes.click()
		notes.typeText("Pharmacy #med")
		let suggestion = app.descendants(matching: .any)["tagSuggestion.medical"]
		XCTAssertTrue(suggestion.waitForExistence(timeout: 5))
		app.typeKey(.tab, modifierFlags: [])
		XCTAssertTrue(waitUntil { (notes.value as? String) == "Pharmacy #medical " })
		app.typeKey(.escape, modifierFlags: [])
	}

	@MainActor
	func testTheClearedSwitchSitsUnderMoreOptionsInTheTransactionSheet() {
		let app = openChecking()
		app.typeKey("n", modifierFlags: .command)
		let sheet = app.descendants(matching: .any)["sheet.transaction"]
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		XCTAssertFalse(sheet.descendants(matching: .any)["transaction.cleared"].exists, "it starts closed")
		sheet.buttons["transaction.more"].click()
		XCTAssertTrue(sheet.descendants(matching: .any)["transaction.cleared"].waitForExistence(timeout: 5))
		app.typeKey(.escape, modifierFlags: [])
	}

	@MainActor
	func testManageTagsOpensSettingsWhereTagsAreAddedHiddenAndFollowedToTheirTransactions() {
		let app = openChecking()
		app.openPalette()
		app.typeText("Manage tags")
		app.typeKey(.return, modifierFlags: [])
		let pane = app.descendants(matching: .any)["settings.tags"]
		XCTAssertTrue(pane.waitForExistence(timeout: 5))
		XCTAssertTrue(pane.buttons["tag.medical"].waitForExistence(timeout: 5))

		pane.buttons["tags.add"].click()
		let name = pane.textFields["tags.new.name"]
		XCTAssertTrue(name.waitForExistence(timeout: 5))
		name.click()
		name.typeText("road-trip\r")
		XCTAssertTrue(pane.buttons["tag.road-trip"].waitForExistence(timeout: 5))
		pane.buttons["tags.new.cancel"].click()

		pane.checkBoxes["tag.select.road-trip"].click()
		XCTAssertTrue(pane.buttons["tags.selected.hide"].waitForExistence(timeout: 5))
		attachScreenshot(of: app, named: "tags-settings")
		pane.buttons["tags.selected.hide"].click()
		XCTAssertTrue(pane.buttons["tag.road-trip"].waitForDisappearance())

		pane.buttons["tag.medical"].rightClick()
		app.menuItems["Show Transactions"].click()
		XCTAssertTrue(pane.waitForDisappearance())
		XCTAssertTrue(waitUntil { app.staticTexts["register.title"].exists && app.staticTexts["register.count"].exists }, "All accounts, filtered")
		XCTAssertTrue(app.buttons["register.chip.tag"].waitForExistence(timeout: 5))
	}

	@MainActor
	func testQuickEntryFillsFromThePayeesLastTransaction() {
		// R-ACC-4, D38
		let app = openChecking()
		app.typeKey("n", modifierFlags: .command)
		let sheet = app.descendants(matching: .any)["sheet.transaction"]
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		let payee = sheet.textFields["transaction.payee"]
		payee.typeText("Fern")
		let suggestion = sheet.buttons["transaction.suggestion.fernwood"]
		XCTAssertTrue(suggestion.waitForExistence(timeout: 5))
		suggestion.click()
		XCTAssertTrue(waitUntil { (sheet.popUpButtons["transaction.envelope"].value as? String) == "Groceries" }, "the envelope comes from the last Fernwood Market transaction")
		XCTAssertEqual(sheet.textFields["amountField"].value as? String, "82.14")
		attachScreenshot(of: app, named: "quick-entry")
		sheet.buttons["transaction.save"].click()
		XCTAssertTrue(sheet.waitForDisappearance())
	}

	@MainActor
	func testTypingPlusAnAmountAfterATransactionsAmountAddsToIt() {
		// PLAN §10 B2: "The same works in transaction amount fields."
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

		let row = app.tables["register.table"].staticTexts["Hardware Barn"].firstMatch
		XCTAssertTrue(row.waitForExistence(timeout: 5))
		row.doubleClick()
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		let field = sheet.textFields["amountField"]
		XCTAssertEqual(field.value as? String, "100.00")
		field.click()
		field.typeKey("a", modifierFlags: .command)
		field.typeText("+12.34")
		XCTAssertEqual(field.value as? String, "100.00+12.34", "typing + over the amount keeps it")
		attachScreenshot(of: app, named: "transaction-amount-editing")
		field.typeKey(.return, modifierFlags: [])
		XCTAssertTrue(sheet.waitForDisappearance(), "Return saves and closes")

		row.doubleClick()
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		XCTAssertEqual(sheet.textFields["amountField"].value as? String, "112.34")
		sheet.buttons["Cancel"].click()
	}

	@MainActor
	func testMovingMoneyOutOfTheBudgetAsksWhatItsFor() {
		// R-XFER-1, R-XFER-4
		let app = openChecking()
		chooseFromMore(app, "register.more", item: "Move Money")
		let sheet = app.descendants(matching: .any)["sheet.moveMoney"]
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		sheet.popUpButtons["moveMoney.to"].click()
		app.menuItems.matching(NSPredicate(format: "title BEGINSWITH 'Brokerage'")).firstMatch.click()
		// The sheet names its amount field, which replaces AmountTextField's own identifier.
		let amount = sheet.textFields["moveMoney.amount"]
		amount.click()
		amount.typeKey("a", modifierFlags: .command)
		amount.typeText("500\t")
		// Each lookup in this sheet takes about two seconds, so five seconds allowed only two tries.
		let after = sheet.staticTexts["moveMoney.to.after"]
		XCTAssertTrue(waitUntil(timeout: 15) { "\(after.label) \(after.value as? String ?? "")".contains("32,300.00") }, "the To account shows its balance after the move")
		let stopped = app.descendants(matching: .any)["save.stopped"]
		XCTAssertFalse(stopped.exists)
		sheet.buttons["moveMoney.save"].click()
		XCTAssertTrue(stopped.waitForExistence(timeout: 10), "money leaving the budget asks what it's for")
		XCTAssertTrue(app.text(of: stopped).contains("Choose what this money is for."))
		sheet.radioButtons["Saving or investing"].click()
		XCTAssertTrue(stopped.waitForNonExistence(timeout: 5))
		sheet.popUpButtons["purpose.envelope"].click()
		app.menuItems["Investments"].click()
		XCTAssertTrue(waitUntil(timeout: 15) { sheet.popUpButtons["purpose.envelope"].value as? String == "Investments" && sheet.buttons["moveMoney.save"].isEnabled })
		attachScreenshot(of: app, named: "move-money-purpose")
		sheet.buttons["moveMoney.save"].click()
		XCTAssertTrue(sheet.waitForDisappearance())
		XCTAssertTrue(app.tables["register.table"].staticTexts["→ To Brokerage"].waitForExistence(timeout: 5))
	}

	@MainActor
	func testPayingTheLoanSplitsPrincipalAndInterest() {
		// R-DEBT-2, DEBT-3: filled from the last payment.
		let app = openChecking()
		chooseFromMore(app, "register.more", item: "Move Money")
		let sheet = app.descendants(matching: .any)["sheet.moveMoney"]
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		sheet.popUpButtons["moveMoney.to"].click()
		app.menuItems.matching(NSPredicate(format: "title BEGINSWITH 'Car loan'")).firstMatch.click()
		let principal = sheet.staticTexts["moveMoney.principal"]
		XCTAssertTrue(waitUntil(timeout: 15) { self.text(principal) == "331.80" }, text(principal))
		XCTAssertTrue(sheet.staticTexts["moveMoney.estimate"].exists)
		attachScreenshot(of: app, named: "move-money-loan")
		sheet.buttons["moveMoney.save"].click()
		XCTAssertTrue(sheet.waitForDisappearance())
		XCTAssertTrue(app.tables["register.table"].staticTexts["Lakeshore Credit Union"].waitForExistence(timeout: 5))
	}

	@MainActor
	func testEditingATransferOpensMoveMoney() {
		// R-XFER-3
		let app = openChecking()
		let table = app.tables["register.table"]
		XCTAssertTrue(table.staticTexts["→ To Savings"].waitForExistence(timeout: 5))
		table.staticTexts["→ To Savings"].firstMatch.doubleClick()
		let sheet = app.descendants(matching: .any)["sheet.moveMoney"]
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		XCTAssertEqual(sheet.buttons["moveMoney.save"].label, "Save")
		sheet.buttons["Cancel"].click()
	}

	@MainActor
	func testRegisterKeepsKeyboardFocusAfterSettingsCloses() {
		let app = openChecking()
		let table = app.tables["register.table"]
		let transfer = table.staticTexts["→ To Savings"].firstMatch
		XCTAssertTrue(transfer.waitForExistence(timeout: 5))
		transfer.click()
		app.typeKey(",", modifierFlags: .command)
		XCTAssertTrue(app.screen("settings").waitForExistence(timeout: 5))
		app.typeKey(.escape, modifierFlags: [])
		XCTAssertTrue(app.screen("settings").waitForDisappearance())
		app.typeKey(.return, modifierFlags: [])
		XCTAssertTrue(app.descendants(matching: .any)["sheet.moveMoney"].waitForExistence(timeout: 5), "Return opens the selected row, so the register has focus and its selection")
		app.buttons["Cancel"].click()
	}

	@MainActor
	func testClickingTheClearedToggleFlipsItEachTime() {
		let app = openChecking()
		let search = app.textFields["register.search"]
		search.click()
		search.typeText("Dinner with Sam\r")
		let count = app.descendants(matching: .any)["register.count"]
		XCTAssertTrue(waitUntil { self.text(count) == "1 transaction" }, text(count))
		let toggle = app.tables["register.table"].buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'register.cleared.'")).firstMatch
		XCTAssertTrue(toggle.waitForExistence(timeout: 5))
		let first = toggle.label
		XCTAssertTrue(["Cleared", "Uncleared"].contains(first), "a row that can change: \(first)")
		let second = first == "Cleared" ? "Uncleared" : "Cleared"
		toggle.click()
		XCTAssertTrue(waitUntil { toggle.label == second }, "the click flipped \(first): \(toggle.label)")
		toggle.click()
		XCTAssertTrue(waitUntil { toggle.label == first }, "and the next click flipped it back: \(toggle.label)")
	}

	@MainActor
	func testDuplicatingAndDeletingFromTheRowMenu() {
		let app = openChecking()
		let search = app.textFields["register.search"]
		search.click()
		search.typeText("Dinner with Sam\r")
		let count = app.descendants(matching: .any)["register.count"]
		XCTAssertTrue(waitUntil { self.text(count) == "1 transaction" }, text(count))
		let table = app.tables["register.table"]
		table.staticTexts["Corner Bistro"].firstMatch.rightClick()
		app.menuItems["Duplicate"].click()
		XCTAssertTrue(waitUntil { self.text(count) == "2 transactions" }, text(count))
		table.staticTexts["Corner Bistro"].firstMatch.rightClick()
		app.menuItems["Delete Transaction"].click()
		app.buttons["Delete Transaction"].click()
		XCTAssertTrue(waitUntil { self.text(count) == "1 transaction" }, text(count))
	}

	@MainActor
	func testReconcilingShowsTheDifferenceAndOnlyFinishesAtZero() {
		// R-ACC-3
		let app = openChecking()
		chooseFromMore(app, "register.more", item: "Reconcile")
		let bar = app.descendants(matching: .any)["reconcile.bar"]
		XCTAssertTrue(bar.waitForExistence(timeout: 5))
		let statement = bar.textFields["reconcile.statement"]
		statement.click()
		statement.typeKey("a", modifierFlags: .command)
		statement.typeText("1\r")
		XCTAssertTrue(bar.descendants(matching: .any)["reconcile.difference"].waitForExistence(timeout: 5))
		XCTAssertFalse(bar.buttons["reconcile.finish"].isEnabled, "a statement that doesn't match can't be finished")
		XCTAssertTrue(bar.buttons["reconcile.adjust"].exists)
		attachScreenshot(of: app, named: "reconcile")
		bar.buttons["Cancel"].click()
		XCTAssertTrue(bar.waitForDisappearance())
	}

	@MainActor
	func testClosingAnAccountMovesItsBalanceAndListsItAsClosed() throws {
		let app = openAccounts()
		let savings = app.descendants(matching: .any)["account.savings"]
		XCTAssertTrue(savings.waitForExistence(timeout: 5))
		let closed = app.descendants(matching: .any)["accounts.closed"]
		let before = closed.reveal(in: app.screen("accounts")).label
		let count = try XCTUnwrap(before.split(separator: " ").last.flatMap { Int($0) }, before)
		savings.reveal(in: app.screen("accounts")).rightClick()
		app.menuItems["Close Account…"].click()
		let sheet = app.descendants(matching: .any)["sheet.closeAccount"]
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		sheet.popUpButtons["closeAccount.destination"].click()
		app.menuItems["Checking"].click()
		sheet.buttons["closeAccount.close"].click()
		XCTAssertTrue(sheet.waitForDisappearance())
		XCTAssertTrue(waitUntil { !savings.exists }, "a closed account leaves the open lanes")
		XCTAssertEqual(closed.reveal(in: app.screen("accounts")).label, "Closed, \(count + 1)")
		closed.click()
		XCTAssertTrue(savings.reveal(in: app.screen("accounts")).exists, "and is listed under Closed")
		XCTAssertTrue(waitUntil { savings.label.contains("balance 0.00") }, savings.label)
		attachScreenshot(of: app, named: "accounts-after-close")
	}

	@MainActor
	func testMovingAnAccountOffBudgetConfirmsFirstAndThenMovesIt() {
		// ST-11.6: nothing is written until the confirm is accepted.
		let app = openAccounts()
		let savings = app.descendants(matching: .any)["account.savings"]
		XCTAssertTrue(savings.waitForExistence(timeout: 5))
		savings.rightClick()
		app.menuItems["Move Off Budget"].click()
		let sheet = app.descendants(matching: .any)["sheet.offBudgetFlip"]
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		func shows(_ words: String) -> Bool {
			sheet.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", words, words)).firstMatch.exists
		}
		XCTAssertTrue(shows("This changes how "))
		XCTAssertTrue(shows("become Unreviewed transfers"))
		XCTAssertFalse(shows("On Net profit for"), "Savings has nothing in October's Net profit")
		attachScreenshot(of: app, named: "off-budget-flip-confirm")
		XCTAssertEqual(sheet.buttons["flip.confirm"].label, "Move Off Budget")
		sheet.buttons["flip.cancel"].click()
		XCTAssertTrue(sheet.waitForDisappearance())

		savings.rightClick()
		XCTAssertTrue(app.menuItems["Move Off Budget"].waitForExistence(timeout: 5), "cancel wrote nothing")
		app.menuItems["Move Off Budget"].click()
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		sheet.buttons["flip.confirm"].click()
		XCTAssertTrue(sheet.waitForDisappearance())

		savings.rightClick()
		XCTAssertTrue(app.menuItems["Move On Budget"].waitForExistence(timeout: 5), "the account is off budget now")
		app.typeKey(.escape, modifierFlags: [])
		attachScreenshot(of: app, named: "accounts-after-flip")
	}

	@MainActor
	func testAnAccountsTypeIsShownAndChangeable() {
		let app = openAccounts()
		let loan = app.descendants(matching: .any)["account.carloan"]
		XCTAssertTrue(loan.waitForExistence(timeout: 5))
		loan.rightClick()
		app.menuItems["Account Type…"].click()
		let sheet = app.descendants(matching: .any)["sheet.accountType"]
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		XCTAssertTrue(sheet.staticTexts["accountType.sentence"].exists || sheet.descendants(matching: .any)["accountType.sentence"].exists)
		attachScreenshot(of: app, named: "account-type-loan")
		sheet.buttons["accountType.label.student_loan"].click()
		sheet.buttons["accountType.label.vehicle"].click()
		XCTAssertTrue(waitUntil { app.text(of: sheet.descendants(matching: .any)["accountType.sentence"]).contains("An asset outside your budget") })
		XCTAssertTrue(sheet.staticTexts["accountType.headline"].exists || sheet.descendants(matching: .any)["accountType.headline"].label == "Vehicle")
		sheet.buttons["accountType.done"].click()
		XCTAssertTrue(sheet.waitForDisappearance())
	}

	@MainActor
	func testTheSidebarOffersAnAccountsTypeToo() {
		let app = openAccounts()
		let row = app.descendants(matching: .any)["sidebar.account.checking"]
		XCTAssertTrue(row.waitForExistence(timeout: 5))
		row.rightClick()
		app.menuItems["Account Type…"].click()
		let sheet = app.descendants(matching: .any)["sheet.accountType"]
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		sheet.buttons["accountType.done"].click()
		XCTAssertTrue(sheet.waitForDisappearance())
	}

	@MainActor
	func testPayeesOpenFromTheAccountsScreen() {
		let app = openAccounts()
		chooseFromMore(app, "accounts.more", item: "Payees")
		let sheet = app.descendants(matching: .any)["sheet.payees"]
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		XCTAssertTrue(sheet.staticTexts["Fernwood Market"].waitForExistence(timeout: 5))
		attachScreenshot(of: app, named: "payees")
		sheet.buttons["Done"].click()
		XCTAssertTrue(sheet.waitForDisappearance())
	}

	@MainActor
	private func openChecking() -> XCUIApplication {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.buttons["envelope.groceries.budgeted"].waitForExistence(timeout: 10))
		app.sidebar("account.checking").click()
		XCTAssertTrue(app.screen("register").waitForExistence(timeout: 5))
		return app
	}

	@MainActor
	private func openAccounts() -> XCUIApplication {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.buttons["envelope.groceries.budgeted"].waitForExistence(timeout: 10))
		app.sidebar("accounts").click()
		XCTAssertTrue(app.screen("accounts").waitForExistence(timeout: 5))
		return app
	}

	private func chooseFromMore(_ app: XCUIApplication, _ menu: String, item: String) {
		app.menuButtons[menu].click()
		app.menuItems[item].click()
	}

	private func text(_ element: XCUIElement) -> String {
		element.label.isEmpty ? (element.value as? String ?? "") : element.label
	}

	/// The loan sheet fills from the last payment and then asks the core for
	/// the split, so its figures can take longer than a plain screen.
	private func waitUntil(timeout: TimeInterval = 5, _ condition: @escaping () -> Bool) -> Bool {
		let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
		return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
	}
}
