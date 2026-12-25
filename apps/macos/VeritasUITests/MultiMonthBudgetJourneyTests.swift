import XCTest

/// design/layouts.md, multi-month budget, against the stub at the default
/// 1280-wide window: three months with November focused, an edit in any
/// column, the arrows and the month count menu.
final class MultiMonthBudgetJourneyTests: XCTestCase {
	override func setUp() {
		continueAfterFailure = false
	}

	@MainActor
	func testThreeMonthsSitSideBySideAroundThisMonth() {
		let app = openBudget(months: 3)
		for month in ["2026-10", "2026-11", "2026-12"] {
			XCTAssertTrue(app.staticTexts["budget.month.\(month)"].exists, month)
			XCTAssertTrue(app.buttons["envelope.groceries.\(month).budgeted"].exists, month)
		}
		XCTAssertEqual(stepperTitle(app), "Oct to Dec 2026")
		XCTAssertEqual(app.staticTexts["budget.month.2026-11"].label, "November, this month")
		XCTAssertFalse(app.buttons["envelope.groceries.budgeted"].exists, "the single-month row is gone")
		attachScreenshot(of: app, named: "multi-month")
	}

	@MainActor
	func testAnEditInAnotherMonthStaysInThatMonth() {
		let app = openBudget(months: 3)
		let december = app.buttons["envelope.groceries.2026-12.budgeted"]
		let november = app.buttons["envelope.groceries.2026-11.budgeted"]
		december.click()
		let field = app.textFields["amountField"]
		XCTAssertTrue(field.waitForExistence(timeout: 5))
		field.typeKey("a", modifierFlags: .command)
		field.typeText("500")
		field.typeKey(.return, modifierFlags: [])
		XCTAssertTrue(waitUntil { december.label == "Budgeted 500.00" }, december.label)
		XCTAssertEqual(november.label, "Budgeted 412.00")
		XCTAssertTrue(field.waitForExistence(timeout: 5), "Return moves down December")
		field.typeKey(.escape, modifierFlags: [])
		XCTAssertTrue(field.waitForDisappearance())
		attachScreenshot(of: app, named: "multi-month-edited")
	}

	@MainActor
	func testCommandArrowsShiftEveryMonthAndArrowsMoveBetweenMonths() {
		let app = openBudget(months: 3)
		app.typeKey(.leftArrow, modifierFlags: .command)
		XCTAssertTrue(waitUntil { self.stepperTitle(app) == "Sep to Nov 2026" }, stepperTitle(app))
		XCTAssertTrue(app.staticTexts["budget.month.2026-09"].exists)

		let groceries = app.descendants(matching: .any)["envelope.groceries.2026-10"]
		groceries.click()
		app.typeKey(.rightArrow, modifierFlags: [])
		app.typeKey(.return, modifierFlags: [])
		let field = app.textFields["amountField"]
		XCTAssertTrue(field.waitForExistence(timeout: 5))
		field.typeKey("a", modifierFlags: .command)
		field.typeText("77")
		field.typeKey(.return, modifierFlags: [])
		XCTAssertTrue(waitUntil { app.buttons["envelope.groceries.2026-11.budgeted"].label == "Budgeted 77.00" }, "→ moved the focus to November")
		field.typeKey(.escape, modifierFlags: [])
	}

	@MainActor
	func testTheMonthCountMenuChangesHowManyMonthsShow() {
		let app = openBudget(months: 3)
		let menu = app.descendants(matching: .any)["budget.monthCount"]
		XCTAssertTrue(menu.exists)
		menu.click()
		XCTAssertFalse(menu.menuItems["6 Months"].isEnabled, "six months need a wider window")
		menu.menuItems["2 Months"].click()
		XCTAssertTrue(
			waitUntil { !app.staticTexts["budget.month.2026-10"].exists && app.staticTexts["budget.month.2026-12"].exists },
			"two months keep November in focus with the next month beside it"
		)
		menu.click()
		menu.menuItems["1 Month"].click()
		XCTAssertTrue(app.buttons["envelope.groceries.budgeted"].waitForExistence(timeout: 5), "one month is the single-month screen")
		XCTAssertTrue(app.descendants(matching: .any)["budget.toBudget"].exists)
	}

	@MainActor
	private func openBudget(months: Int) -> XCUIApplication {
		let app = XCUIApplication.veritas(stub: "open", ["-budget.monthCount", String(months)])
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		XCTAssertTrue(app.buttons["envelope.groceries.2026-11.budgeted"].waitForExistence(timeout: 10))
		return app
	}

	private func stepperTitle(_ app: XCUIApplication) -> String {
		let label = app.staticTexts["budget.monthLabel"]
		return (label.value as? String) ?? label.label
	}

	private func waitUntil(_ condition: @escaping () -> Bool) -> Bool {
		let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
		return XCTWaiter().wait(for: [expectation], timeout: 5) == .completed
	}
}
