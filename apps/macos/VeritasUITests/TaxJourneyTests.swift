import XCTest

/// The Tax summary against the stub (R-REP-8): years, a bucket's rows, the
/// conflict, and both CSV exports reaching a save panel.
final class TaxJourneyTests: XCTestCase {
	override func setUp() {
		continueAfterFailure = false
	}

	@MainActor
	func testTaxShowsTheBucketsAndTheConflict() {
		let app = openTax()
		XCTAssertTrue(app.buttons["tax.bucket.charitable"].waitForExistence(timeout: 5))
		XCTAssertTrue(app.buttons["tax.bucket.charitable"].label.hasPrefix("Charitable giving, 130.00"), app.buttons["tax.bucket.charitable"].label)
		let business = app.buttons["tax.bucket.business_expense"]
		XCTAssertTrue(business.label.hasPrefix("Business expenses, \u{2212}15.00"), "a negative total stays negative: \(business.label)")
		XCTAssertTrue(business.label.contains("Refunds or reversals exceed what was counted."), "TAX-4's note: \(business.label)")
		let conflicts = app.descendants(matching: .any)["tax.conflicts"]
		XCTAssertTrue(conflicts.exists)
		XCTAssertTrue(app.staticTexts["Needs a decision"].exists)
		XCTAssertTrue(conflicts.descendants(matching: .any)["tax.row.tax-glasses"].exists)
		attachScreenshot(of: app, named: "tax")
	}

	@MainActor
	func testChangingTheYearShowsThatYear() {
		let app = openTax()
		choose("2025", in: app)
		XCTAssertTrue(app.descendants(matching: .any)["tax.title"].waitForValueOrLabel("2025"))
		XCTAssertTrue(app.buttons["tax.bucket.interest_income"].label.hasPrefix("Interest income, 23.90"), app.buttons["tax.bucket.interest_income"].label)
		XCTAssertFalse(app.descendants(matching: .any)["tax.conflicts"].exists, "2025 has no conflicts")
		app.buttons["tax.previous"].click()
		XCTAssertTrue(app.descendants(matching: .any)["tax.empty"].waitForExistence(timeout: 5))
		attachScreenshot(of: app, named: "tax-2024")
		app.buttons["tax.next"].click()
		XCTAssertTrue(app.buttons["tax.bucket.charitable"].waitForExistence(timeout: 5))
		XCTAssertTrue(app.buttons["tax.bucket.charitable"].label.hasPrefix("Charitable giving, 100.00"), app.buttons["tax.bucket.charitable"].label)
	}

	@MainActor
	func testABucketOpensIntoItsRows() {
		let app = openTax()
		let medical = app.buttons["tax.bucket.medical"]
		XCTAssertTrue(medical.waitForExistence(timeout: 5))
		let pharmacy = app.descendants(matching: .any)["tax.row.tax-pharmacy"]
		XCTAssertFalse(pharmacy.exists)
		medical.click()
		XCTAssertTrue(pharmacy.waitForExistence(timeout: 5))
		XCTAssertTrue(app.descendants(matching: .any)["tax.row.tax-doctor"].exists)
		attachScreenshot(of: app, named: "tax-medical")
		medical.click()
		XCTAssertTrue(pharmacy.waitForDisappearance())
	}

	@MainActor
	func testTheSummaryExportOpensASavePanel() {
		let app = openTax()
		export("Summary CSV…", in: app)
		assertSavePanel(named: "veritas-tax-summary-2026.csv", in: app)
	}

	@MainActor
	func testTheDetailExportOpensASavePanel() {
		let app = openTax()
		export("Detail CSV…", in: app)
		assertSavePanel(named: "veritas-tax-detail-2026.csv", in: app)
	}

	@MainActor
	func testThePDFExportOpensASavePanel() {
		let app = openTax()
		export("PDF…", in: app)
		assertSavePanel(named: "Stub Tax summary 2026.pdf", in: app)
	}

	/// TAX-9, TAX-10: the dialog lists envelopes and tags with their saved buckets,
	/// and saving an envelope and a tag together is one "Change Tax Buckets" step.
	@MainActor
	func testChoosingEnvelopesAndTagsSavesAsOneStep() {
		let app = openTax()
		let choose = app.buttons["tax.chooseEnvelopes"]
		XCTAssertTrue(choose.waitForExistence(timeout: 5))
		XCTAssertEqual(choose.label, "Choose Envelopes and Tags…")
		choose.click()
		XCTAssertTrue(app.staticTexts["Tax buckets for envelopes and tags"].waitForExistence(timeout: 5))
		let gifts = app.popUpButtons["taxSetup.envelope.gifts"]
		XCTAssertTrue(gifts.waitForExistence(timeout: 5))
		XCTAssertEqual(gifts.value as? String, "Charitable giving", "an envelope shows the bucket it already has")
		XCTAssertEqual(app.popUpButtons["taxSetup.tag.hsa"].value as? String, "HSA contributions", "a mapped tag no note uses is still listed")
		let save = app.buttons["taxSetup.save"]
		XCTAssertFalse(save.isEnabled, "nothing to save yet")

		let household = app.popUpButtons["taxSetup.envelope.household"]
		household.click()
		app.menuItems["Business expenses"].click()
		let donation = app.popUpButtons["taxSetup.tag.donation"]
		donation.click()
		app.menuItems["Charitable giving"].click()
		XCTAssertTrue(save.isEnabled)
		attachScreenshot(of: app, named: "tax-setup")
		save.click()
		XCTAssertTrue(save.waitForDisappearance())

		app.menuBars.menuBarItems["Edit"].click()
		let undo = app.menuBars.menuItems["Undo Change Tax Buckets"]
		XCTAssertTrue(undo.waitForExistence(timeout: 5))
		undo.click()
		choose.click()
		XCTAssertTrue(household.waitForExistence(timeout: 5))
		XCTAssertEqual(household.value as? String, "None", "one undo takes back the envelope")
		XCTAssertEqual(donation.value as? String, "Not mapped", "and the tag with it")
		app.buttons["Cancel"].click()
	}

	/// The envelope's menu lists every bucket and sets one as one step. The screenshots show the checkmark.
	@MainActor
	func testTheEnvelopeMenuSetsATaxBucket() {
		let app = XCUIApplication.veritas(stub: "open")
		let gifts = app.descendants(matching: .any)["envelope.gifts"]
		XCTAssertTrue(gifts.waitForExistence(timeout: 10))
		gifts.rightClick()
		let submenu = app.menuItems["Tax Bucket"]
		XCTAssertTrue(submenu.waitForExistence(timeout: 5))
		submenu.hover()
		let charitable = app.menuItems["Charitable giving"]
		XCTAssertTrue(charitable.waitForExistence(timeout: 5))
		attachScreenshot(of: app, named: "envelope-tax-bucket", wholeScreen: true)
		app.menuItems["Education"].click()

		app.menuBars.menuBarItems["Edit"].click()
		XCTAssertTrue(app.menuBars.menuItems["Undo Change Tax Bucket"].waitForExistence(timeout: 5))
		app.typeKey(.escape, modifierFlags: [])
		gifts.rightClick()
		app.menuItems["Tax Bucket"].hover()
		XCTAssertTrue(app.menuItems["Education"].waitForExistence(timeout: 5))
		attachScreenshot(of: app, named: "envelope-tax-bucket-education", wholeScreen: true)
		app.typeKey(.escape, modifierFlags: [])
	}

	/// The stub's tax data is 2026's, so each journey starts there whatever today is.
	@MainActor
	private func openTax() -> XCUIApplication {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.buttons["envelope.groceries.budgeted"].waitForExistence(timeout: 10))
		app.typeKey("6", modifierFlags: .command)
		app.reportTile("tax").click()
		XCTAssertTrue(app.screen("tax").waitForExistence(timeout: 5))
		choose("2026", in: app)
		XCTAssertTrue(app.descendants(matching: .any)["tax.title"].waitForValueOrLabel("2026"))
		return app
	}

	@MainActor
	private func choose(_ year: String, in app: XCUIApplication) {
		let picker = app.popUpButtons["tax.yearPicker"]
		XCTAssertTrue(picker.waitForExistence(timeout: 5))
		picker.click()
		app.menuItems[year].click()
	}

	@MainActor
	private func export(_ item: String, in app: XCUIApplication) {
		let menu = app.descendants(matching: .any)["tax.export"]
		XCTAssertTrue(menu.waitForExistence(timeout: 5))
		menu.click()
		let choice = app.menuItems[item]
		XCTAssertTrue(choice.waitForExistence(timeout: 5))
		choice.click()
	}

	/// The panel opens as a sheet on the window, as Statements' does, with the
	/// TAX-5 file name. Cancel closes it without writing.
	@MainActor
	private func assertSavePanel(named name: String, in app: XCUIApplication) {
		let panel = app.sheets.firstMatch
		XCTAssertTrue(panel.waitForExistence(timeout: 10), "the save panel opens on the window")
		let field = panel.textFields["saveAsNameTextField"]
		XCTAssertTrue(field.waitForExistence(timeout: 5))
		XCTAssertEqual(field.value as? String, name)
		attachScreenshot(of: app, named: name)
		panel.buttons["Cancel"].click()
		XCTAssertTrue(panel.waitForDisappearance())
	}
}

private extension XCUIElement {
	/// SwiftUI puts a combined element's text in `value` or `label`, depending on the element.
	func waitForValueOrLabel(_ text: String, timeout: TimeInterval = 5) -> Bool {
		let predicate = NSPredicate { object, _ in
			guard let element = object as? XCUIElement, element.exists else { return false }
			return element.label.contains(text) || (element.value as? String)?.contains(text) == true
		}
		return XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: self)], timeout: timeout) == .completed
	}
}
