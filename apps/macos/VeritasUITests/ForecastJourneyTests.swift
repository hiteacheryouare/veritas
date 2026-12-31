import XCTest

/// Forecast against the stub (R-FC-1, R-FC-2, R-FC-4): the four horizons with their
/// bands, and a what-if joining the compare.
/// The stub's baseline grows from whatever today is, so the figures hold on any day.
final class ForecastJourneyTests: XCTestCase {
	override func setUp() {
		continueAfterFailure = false
	}

	@MainActor
	func testForecastShowsTheFourHorizonsWithTheirBands() {
		let app = openForecast()
		let expected: [(horizon: String, netWorth: String, band: String)] = [
			("3 months", "$26,240.00", "$25,330.00 to $26,720.00"),
			("6 months", "$28,160.00", "$26,630.00 to $28,970.00"),
			("10 months", "$30,720.00", "$28,470.00 to $31,910.00"),
			("12 months", "$32,000.00", "$29,430.00 to $33,360.00")
		]
		for (horizon, netWorth, band) in expected {
			horizonButton(horizon, in: app).click()
			XCTAssertTrue(element(app, "forecast.hero").waitForText(netWorth), "\(horizon): \(element(app, "forecast.hero").debugText)")
			let bandLine = element(app, "forecast.band")
			XCTAssertTrue(bandLine.waitForText(band), "\(horizon): \(bandLine.debugText)")
			XCTAssertTrue(element(app, "forecast.compare.baseline").waitForText(netWorth))
		}
		XCTAssertTrue(element(app, "forecast.chart").exists)
		attachScreenshot(of: app, named: "forecast")

		app.buttons["forecast.method"].click()
		let notes = element(app, "forecast.method.notes")
		XCTAssertTrue(notes.waitForExistence(timeout: 5), "FC-4's method opens on request")
		XCTAssertTrue(notes.staticTexts.matching(NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", "14 past months", "14 past months")).firstMatch.exists, "FC-4: what the range is made from")
		let estimate = "Past one month, the band is an estimate. Bills and paychecks count at their expected amounts, and a big cost with no bill can fall outside it."
		XCTAssertTrue(notes.staticTexts.matching(NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", estimate, estimate)).firstMatch.exists)
		XCTAssertTrue(app.staticTexts["Market returns, inflation and changes in what things are worth are left out unless a what-if adds them."].exists)
		attachScreenshot(of: app, named: "forecast-method", wholeScreen: true)
	}

	@MainActor
	func testAddingAWhatIfChangesTheCompare() {
		let app = openForecast()
		XCTAssertTrue(element(app, "forecast.compare.baseline").waitForText("$32,000.00"))
		app.buttons["forecast.addWhatIf"].click()
		let sheet = element(app, "sheet.newWhatIf")
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		let name = sheet.textFields["whatIf.name"]
		name.click()
		name.typeText("Vacation")
		let amount = sheet.textFields["amountField"]
		amount.click()
		amount.typeKey("a", modifierFlags: .command)
		amount.typeText("2000")
		attachScreenshot(of: app, named: "new-what-if")
		sheet.buttons["whatIf.create"].click()
		XCTAssertTrue(sheet.waitForDisappearance())

		let whatIf = element(app, "forecast.compare.what-if-1")
		XCTAssertTrue(whatIf.waitForExistence(timeout: 5), "a new what-if joins the compare")
		XCTAssertTrue(whatIf.waitForText("Vacation"), whatIf.debugText)
		XCTAssertTrue(whatIf.waitForText("$30,000.00"), "the $2,000 lowers net worth at 12 months: \(whatIf.debugText)")
		XCTAssertTrue(whatIf.waitForText("\u{2212}$2,000.00"), "v18: the core's difference from the baseline: \(whatIf.debugText)")
		element(app, "forecast.accountsDisclosure").firstMatch.click()
		let accounts = element(app, "forecast.accounts")
		XCTAssertTrue(accounts.staticTexts["Vacation"].waitForExistence(timeout: 5), "the what-if gets a column in Accounts")
		XCTAssertTrue(accounts.staticTexts["\u{2212}$2,000.00"].exists, "Checking carries the difference")
		XCTAssertTrue(element(app, "forecast.compare.baseline").waitForText("$32,000.00"), "the baseline stays put")
		horizonButton("3 months", in: app).click()
		XCTAssertTrue(whatIf.waitForText("$24,240.00"), whatIf.debugText)
		attachScreenshot(of: app, named: "forecast-compare")

		app.buttons["forecast.compare.remove.what-if-1"].click()
		XCTAssertTrue(whatIf.waitForDisappearance())
		XCTAssertTrue(app.buttons["forecast.compare.add.what-if-1"].waitForExistence(timeout: 5), "it stays a what-if, out of the compare")
	}

	@MainActor
	private func openForecast() -> XCUIApplication {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.buttons["envelope.groceries.budgeted"].waitForExistence(timeout: 10))
		app.sidebar("forecast").click()
		XCTAssertTrue(app.screen("forecast").waitForExistence(timeout: 5))
		return app
	}

	@MainActor
	private func horizonButton(_ title: String, in app: XCUIApplication) -> XCUIElement {
		let button = element(app, "forecast.horizon").radioButtons[title]
		XCTAssertTrue(button.waitForExistence(timeout: 5), title)
		return button
	}

	@MainActor
	private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
		app.descendants(matching: .any)[id]
	}
}

private extension XCUIElement {
	/// A combined element keeps its text in `label` or `value`, depending on the element.
	var debugText: String {
		"\(label) \(value as? String ?? "")"
	}

	func waitForText(_ text: String, timeout: TimeInterval = 5) -> Bool {
		let predicate = NSPredicate { object, _ in
			guard let element = object as? XCUIElement, element.exists else { return false }
			return element.label.contains(text) || (element.value as? String)?.contains(text) == true
		}
		return XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: self)], timeout: timeout) == .completed
	}
}
