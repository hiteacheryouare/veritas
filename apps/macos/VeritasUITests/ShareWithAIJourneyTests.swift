import XCTest

/// Share with an AI: the choices change the preview, and the text can be copied.
final class ShareWithAIJourneyTests: XCTestCase {
	override func setUp() {
		continueAfterFailure = false
	}

	@MainActor
	func testHidingPayeesChangesThePreviewAndCopyPutsTheTextOnThePasteboard() {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		app.screen("budget").click()

		app.typeKey("k", modifierFlags: .command)
		let field = app.textFields["palette.field"]
		XCTAssertTrue(field.waitForExistence(timeout: 5))
		field.typeText("share with\r")

		let preview = app.descendants(matching: .any)["shareWithAI.preview"]
		XCTAssertTrue(preview.waitForExistence(timeout: 5))
		func previewShows(_ text: String) -> XCUIElement {
			app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", text, text)).firstMatch
		}
		XCTAssertTrue(previewShows("Corner Cafe").waitForExistence(timeout: 5))
		attachScreenshot(of: app, named: "share-with-ai")

		app.checkBoxes["shareWithAI.hidePayees"].click()
		XCTAssertTrue(previewShows("Payee 1").waitForExistence(timeout: 5))
		XCTAssertFalse(previewShows("Corner Cafe").exists)

		let copy = app.buttons["shareWithAI.copyMarkdown"]
		XCTAssertTrue(copy.waitForExistence(timeout: 5))
		XCTAssertTrue(copy.isEnabled)
		copy.click()
		XCTAssertTrue(app.buttons["Copied Markdown"].waitForExistence(timeout: 5))
		XCTAssertEqual(NSPasteboard.general.string(forType: .string), "# Snapshot as of \(XCUIApplication.pinnedToday)\n\n- Payee 1")

		app.typeKey(.escape, modifierFlags: [])
		XCTAssertTrue(preview.waitForDisappearance(), "Escape closes the sheet")
	}
}
