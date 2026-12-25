import XCTest

/// design/layouts.md, multi-month budget: a right-click in a month's cell
/// acts on that month, as Actual's per-month cell menus do. Three months on
/// the stub, November focused on open.
final class MultiMonthContextMenuJourneyTests: XCTestCase {
	override func setUp() {
		continueAfterFailure = false
	}

	@MainActor
	func testEditBudgetedAmountFromTheMenuEditsTheMonthThatWasRightClicked() {
		let app = XCUIApplication.veritas(stub: "open", ["-budget.monthCount", "3"])
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		let decemberCell = app.descendants(matching: .any)["envelope.groceries.2026-12"]
		XCTAssertTrue(decemberCell.waitForExistence(timeout: 10))
		let november = app.buttons["envelope.groceries.2026-11.budgeted"]
		let december = app.buttons["envelope.groceries.2026-12.budgeted"]
		let novemberBefore = november.label

		decemberCell.rightClick()
		app.menuItems["Edit Budgeted Amount"].click()
		let field = app.textFields["amountField"]
		XCTAssertTrue(field.waitForExistence(timeout: 5))
		field.typeKey("a", modifierFlags: .command)
		field.typeText("321")
		field.typeKey(.return, modifierFlags: [])
		field.typeKey(.escape, modifierFlags: [])
		XCTAssertTrue(waitUntil { december.label == "Budgeted 321.00" }, "December, the column right-clicked, was edited: \(december.label)")
		XCTAssertEqual(november.label, novemberBefore, "November, the focused column, is untouched")
	}

	/// The stub ends in December, so the window steps back: December focused
	/// on the right, then ⌘← puts November on the right with the focus.
	@MainActor
	func testTheRowMoreMenuActsOnTheFocusedMonthAfterTheMonthsStepAndTheCountChanges() {
		let app = XCUIApplication.veritas(stub: "open", ["-budget.monthCount", "3"])
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		let decemberCell = app.descendants(matching: .any)["envelope.groceries.2026-12"]
		XCTAssertTrue(decemberCell.waitForExistence(timeout: 10))
		decemberCell.click()
		app.typeKey(.leftArrow, modifierFlags: .command)
		XCTAssertTrue(app.staticTexts["budget.month.2026-09"].waitForExistence(timeout: 5), "⌘← steps the months back")
		let october = app.buttons["envelope.groceries.2026-10.budgeted"]
		let november = app.buttons["envelope.groceries.2026-11.budgeted"]

		editFromTheMoreMenu(app, heading: "November", typing: "654")
		XCTAssertTrue(waitUntil { november.label == "Budgeted 654.00" }, "November, focused on the right, was edited: \(november.label)")
		let octoberBefore = october.label

		let count = app.descendants(matching: .any)["budget.monthCount"]
		count.click()
		count.menuItems["2 Months"].click()
		XCTAssertTrue(waitUntil { !app.staticTexts["budget.month.2026-09"].exists }, "two months on screen")
		XCTAssertTrue(november.exists, "the focused month stays on screen")

		editFromTheMoreMenu(app, heading: "November", typing: "655")
		XCTAssertTrue(waitUntil { november.label == "Budgeted 655.00" }, "still November after the count changed: \(november.label)")
		if october.exists {
			XCTAssertEqual(october.label, octoberBefore, "October is untouched")
		}
	}

	@MainActor
	func testOneMonthInAWideWindowFindsItsWayBackToSeveral() {
		let app = XCUIApplication.veritas(stub: "open", ["-budget.monthCount", "1"])
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		XCTAssertTrue(app.buttons["envelope.groceries.budgeted"].waitForExistence(timeout: 10), "one month is the single-month page")
		let count = app.descendants(matching: .any)["budget.monthCount"]
		XCTAssertTrue(count.waitForExistence(timeout: 5), "the single-month page offers the month count menu when more months fit")
		count.click()
		XCTAssertTrue(count.menuItems["3 Months"].isEnabled, "the default window fits three")
		count.menuItems["3 Months"].click()
		XCTAssertTrue(app.buttons["envelope.groceries.2026-12.budgeted"].waitForExistence(timeout: 5), "three months again")
		XCTAssertTrue(app.staticTexts["budget.month.2026-10"].exists)
		XCTAssertFalse(app.buttons["envelope.groceries.budgeted"].exists)
	}

	/// Selects Groceries by its name, which focuses no month, then edits from the row's More menu.
	@MainActor
	private func editFromTheMoreMenu(_ app: XCUIApplication, heading: String, typing amount: String) {
		let name = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'envelope.groceries.title'")).firstMatch
		XCTAssertTrue(name.waitForExistence(timeout: 5))
		name.click()
		let more = app.descendants(matching: .any)["envelope.groceries.more"]
		XCTAssertTrue(more.waitForExistence(timeout: 5), "the More menu shows on the selected row")
		more.click()
		XCTAssertTrue(app.menuItems[heading].waitForExistence(timeout: 5), "the menu is headed with the focused month, \(heading)")
		app.menuItems["Edit Budgeted Amount"].click()
		let field = app.textFields["amountField"]
		XCTAssertTrue(field.waitForExistence(timeout: 5))
		field.typeKey("a", modifierFlags: .command)
		field.typeText(amount)
		field.typeKey(.return, modifierFlags: [])
		field.typeKey(.escape, modifierFlags: [])
		XCTAssertTrue(field.waitForDisappearance())
	}

	private func waitUntil(_ condition: @escaping () -> Bool) -> Bool {
		let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
		return XCTWaiter().wait(for: [expectation], timeout: 5) == .completed
	}
}
