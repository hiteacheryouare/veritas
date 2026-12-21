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

		XCTExpectFailure("The row's context menu acts on the focused month, not the right-clicked column")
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

	private func waitUntil(_ condition: @escaping () -> Bool) -> Bool {
		let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
		return XCTWaiter().wait(for: [expectation], timeout: 5) == .completed
	}
}
