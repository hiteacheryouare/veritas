import XCTest

/// Budgets as `.veritas` files (D85 Phase B): New Budget saves where the save
/// panel says, edits are saved to the file, and a relaunch opens it again.
/// Against the real core; UI tests can't drive a save panel, so the app's
/// test panels answer with a file in a scratch folder.
final class DocumentJourneyTests: XCTestCase {
	override func setUp() {
		continueAfterFailure = false
	}

	@MainActor
	func testANewBudgetIsSavedAndReopensAfterARelaunch() {
		let app = launch(keepingDocuments: false)
		XCTAssertTrue(app.buttons["newBudget"].waitForExistence(timeout: 10))
		app.buttons["newBudget"].click()
		app.createBudgetThroughOnboarding(named: "Household", account: "Everyday", balance: "100")
		let cell = firstBudgetedCell(app)
		XCTAssertTrue(cell.waitForExistence(timeout: 10))
		let cellID = cell.identifier
		budget(app, cellID, "50")
		XCTAssertTrue(waitUntil { app.buttons[cellID].label == "Budgeted 50.00" }, app.buttons[cellID].label)
		XCTAssertFalse(app.descendants(matching: .any)["documentBanner"].exists, "the save went through")

		app.typeKey("q", modifierFlags: .command)
		XCTAssertTrue(waitUntil { app.state == .notRunning }, "quitting waited for the last save, then quit")

		let relaunched = launch(keepingDocuments: true)
		let switcher = relaunched.descendants(matching: .any)["budgetSwitcher"]
		XCTAssertTrue(waitUntil { self.text(of: switcher).contains("Household") }, "the budget opens again: \(text(of: switcher))")
		XCTAssertTrue(relaunched.buttons[cellID].waitForExistence(timeout: 10))
		XCTAssertEqual(relaunched.buttons[cellID].label, "Budgeted 50.00", "the edit is in the file")
		XCTAssertFalse(relaunched.descendants(matching: .any)["readOnlyBanner"].exists)
		XCTAssertFalse(relaunched.descendants(matching: .any)["documentBanner"].exists)
		attachScreenshot(of: relaunched, named: "document-reopened")
		relaunched.terminate()
	}

	@MainActor
	private func launch(keepingDocuments: Bool) -> XCUIApplication {
		let app = XCUIApplication()
		app.launchArguments = ["-ApplePersistenceIgnoreState", "YES", "-VeritasRealCore", "YES", "-VeritasKeepDocuments", keepingDocuments ? "YES" : "NO"]
		app.launch()
		return app
	}

	@MainActor
	private func budget(_ app: XCUIApplication, _ cellID: String, _ amount: String) {
		app.buttons[cellID].click()
		let field = app.textFields["amountField"]
		XCTAssertTrue(field.waitForExistence(timeout: 5))
		field.typeText(amount)
		field.typeKey(.return, modifierFlags: [])
		field.typeKey(.escape, modifierFlags: [])
		XCTAssertTrue(field.waitForDisappearance())
	}

	@MainActor
	private func firstBudgetedCell(_ app: XCUIApplication) -> XCUIElement {
		app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'envelope.' AND identifier ENDSWITH '.budgeted'")).firstMatch
	}

	@MainActor
	private func text(of element: XCUIElement) -> String {
		[element.label, element.value as? String, element.title].compactMap(\.self).joined(separator: " ")
	}

	private func waitUntil(_ condition: @escaping () -> Bool) -> Bool {
		let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
		return XCTWaiter().wait(for: [expectation], timeout: 15) == .completed
	}
}
