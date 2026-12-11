import XCTest

/// File, Export as YNAB CSV and Export as OFX against the stub (D86 phase 5):
/// what the file leaves out is shown before the save panel, and Cancel there
/// writes nothing.
final class ExportJourneyTests: XCTestCase {
	override func setUp() {
		continueAfterFailure = false
	}

	@MainActor
	func testYNABCSVShowsWhatItLeavesOutThenAsksWhereToSave() {
		let app = XCUIApplication.veritas(stub: "open")
		chooseExport("Export as YNAB CSV…", in: app)
		let dialog = reviewDialog(in: app)
		XCTAssertTrue(dialog.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@ OR value BEGINSWITH %@", "Before you save", "Before you save")).firstMatch.exists)
		XCTAssertTrue(
			dialog.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "into YNAB by file", "into YNAB by file")).firstMatch.exists,
			"the loss line is shown before saving"
		)
		attachScreenshot(of: app, named: "ynab-review", wholeScreen: true)
		dialog.buttons["Save…"].click()
		let panel = app.sheets.firstMatch
		XCTAssertTrue(panel.waitForExistence(timeout: 10), "the save panel opens after the review")
		panel.buttons["Cancel"].click()
		XCTAssertTrue(panel.waitForDisappearance())
	}

	@MainActor
	func testOFXShowsWhatItLeavesOutAndCancelStopsBeforeTheSavePanel() {
		let app = XCUIApplication.veritas(stub: "open")
		chooseExport("Export as OFX…", in: app)
		let dialog = reviewDialog(in: app)
		XCTAssertTrue(
			dialog.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "into an OFX file", "into an OFX file")).firstMatch.exists,
			"the loss line is shown before saving"
		)
		attachScreenshot(of: app, named: "ofx-review", wholeScreen: true)
		dialog.buttons["Cancel"].click()
		XCTAssertTrue(dialog.waitForDisappearance())
		XCTAssertFalse(app.sheets.firstMatch.waitForExistence(timeout: 3), "no save panel after Cancel")
	}

	@MainActor
	private func chooseExport(_ item: String, in app: XCUIApplication) {
		XCTAssertTrue(app.buttons["envelope.groceries.budgeted"].waitForExistence(timeout: 10))
		app.menuBars.menuBarItems["File"].click()
		let choice = app.menuItems[item]
		XCTAssertTrue(choice.waitForExistence(timeout: 5), item)
		XCTAssertTrue(choice.isEnabled, item)
		choice.click()
	}

	@MainActor
	private func reviewDialog(in app: XCUIApplication) -> XCUIElement {
		let dialog = app.dialogs.firstMatch
		XCTAssertTrue(dialog.waitForExistence(timeout: 10), "the review opens before the save panel")
		return dialog
	}
}
