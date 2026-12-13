import XCTest

/// Statements against the stub (R-REP-7): each statement opens as its page,
/// the period changes what it covers, and Export PDF asks where to save.
final class StatementsJourneyTests: XCTestCase {
	override func setUp() {
		continueAfterFailure = false
	}

	@MainActor
	func testEachStatementOpens() {
		let app = openStatements()
		let title = app.staticTexts["statements.title"]
		for (segment, heading, line) in [
			("Balance sheet", "Balance sheet", "statements.line.netWorth"),
			("Income statement", "Income statement", "statements.line.netIncome"),
			("Owner's equity", "Statement of owner's equity", "statements.line.closing"),
			("Cash flow", "Cash flow statement", "statements.line.netCashFlow")
		] {
			choose(segment, in: app)
			XCTAssertTrue(waitUntil { self.text(title) == heading }, "\(segment): \(text(title))")
			XCTAssertTrue(app.descendants(matching: .any)[line].waitForExistence(timeout: 5), line)
			XCTAssertTrue(text(app.staticTexts["statements.footnote"]).contains("not been prepared, reviewed or audited by an accountant"), "\(segment) carries the footnote")
			attachScreenshot(of: app, named: segment)
		}
	}

	@MainActor
	func testTheBalanceSheetStepsBackAMonthEnd() {
		let app = openStatements()
		let basis = app.staticTexts["statements.basis"]
		XCTAssertTrue(basis.waitForExistence(timeout: 5))
		let before = text(basis)
		XCTAssertTrue(before.hasPrefix("As of "), before)
		app.buttons["statements.previous"].click()
		XCTAssertTrue(waitUntil { self.text(basis) != before && self.text(basis).hasPrefix("As of ") }, text(basis))
		XCTAssertTrue(app.buttons["statements.next"].isEnabled, "a past date can step forward again")
		XCTAssertTrue(app.buttons["statements.period"].exists, "the period button sits between the arrows")
		attachScreenshot(of: app, named: "balance-sheet-earlier")
	}

	@MainActor
	func testOwnersEquityCoversTheChosenYear() {
		let app = openStatements()
		choose("Owner's equity", in: app)
		let basis = app.staticTexts["statements.basis"]
		XCTAssertTrue(waitUntil { !self.text(basis).hasPrefix("As of") }, text(basis))
		app.buttons["statements.period"].click()
		let year = app.descendants(matching: .any)["statements.range"].radioButtons["Year"]
		XCTAssertTrue(year.waitForExistence(timeout: 5))
		year.click()
		XCTAssertTrue(waitUntil { self.text(basis).hasPrefix("January to December") }, text(basis))
		let thisYear = text(basis)
		app.buttons["statements.previous"].click()
		XCTAssertTrue(waitUntil { self.text(basis) != thisYear && self.text(basis).hasPrefix("January to December") }, text(basis))
		attachScreenshot(of: app, named: "owners-equity-year")
	}

	@MainActor
	func testExportOpensASavePanel() {
		let app = openStatements()
		export("Balance sheet…", in: app)
		assertSavePanel(named: "export-panel", in: app)
	}

	@MainActor
	func testTheFourStatementPDFOpensASavePanel() {
		let app = openStatements()
		export("All four statements…", in: app)
		let panel = assertSavePanel(named: "export-all-panel", in: app, keepOpen: true)
		let field = panel.textFields["saveAsNameTextField"]
		XCTAssertTrue((field.value as? String)?.hasPrefix("Stub Statements ") == true, String(describing: field.value))
		panel.buttons["Cancel"].click()
		XCTAssertTrue(panel.waitForDisappearance())
	}

	@MainActor
	func testThePacketSheetListsThePagesAndTakesAPreface() {
		let app = openStatements()
		export("Statement packet…", in: app)
		let sheet = app.descendants(matching: .any)["statements.packet"]
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		let add = app.descendants(matching: .any)["statements.packet.add"]
		add.click()
		app.menuItems["Preface"].click()
		let text = app.textViews["statements.packet.text"]
		XCTAssertTrue(text.waitForExistence(timeout: 5))
		text.click()
		text.typeText("Dear reader")
		attachScreenshot(of: app, named: "statement-packet")
		app.buttons["Done"].click()
		XCTAssertTrue(sheet.waitForDisappearance())
		export("Statement packet…", in: app)
		XCTAssertTrue(app.descendants(matching: .any)["statements.packet"].waitForExistence(timeout: 5))
		app.buttons["Done"].click()
	}

	@MainActor
	private func export(_ item: String, in app: XCUIApplication) {
		let menu = app.descendants(matching: .any)["statements.export"]
		XCTAssertTrue(menu.waitForExistence(timeout: 5))
		XCTAssertTrue(waitUntil { menu.isEnabled })
		menu.click()
		let choice = app.menuItems[item]
		XCTAssertTrue(choice.waitForExistence(timeout: 5))
		choice.click()
	}

	@MainActor
	@discardableResult
	private func assertSavePanel(named name: String, in app: XCUIApplication, keepOpen: Bool = false) -> XCUIElement {
		let panel = app.sheets.firstMatch
		XCTAssertTrue(panel.waitForExistence(timeout: 10), "the save panel opens on the window")
		attachScreenshot(of: app, named: name)
		if !keepOpen {
			panel.buttons["Cancel"].click()
			XCTAssertTrue(panel.waitForDisappearance())
		}
		return panel
	}

	@MainActor
	private func openStatements() -> XCUIApplication {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.buttons["envelope.groceries.budgeted"].waitForExistence(timeout: 10))
		app.sidebar("insights").click()
		app.switchPage(to: "Statements")
		XCTAssertTrue(app.screen("statements").waitForExistence(timeout: 5))
		XCTAssertTrue(app.descendants(matching: .any)["statements.paper"].waitForExistence(timeout: 5))
		return app
	}

	@MainActor
	private func choose(_ title: String, in app: XCUIApplication) {
		let picker = app.popUpButtons["statements.kind"]
		XCTAssertTrue(picker.waitForExistence(timeout: 5))
		picker.click()
		let item = picker.menuItems[title]
		XCTAssertTrue(item.waitForExistence(timeout: 5))
		item.click()
	}

	/// SwiftUI puts a combined element's text in `value` rather than `label`.
	private func text(_ element: XCUIElement) -> String {
		element.label.isEmpty ? (element.value as? String ?? "") : element.label
	}

	private func waitUntil(_ condition: @escaping () -> Bool) -> Bool {
		let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
		return XCTWaiter().wait(for: [expectation], timeout: 5) == .completed
	}
}
