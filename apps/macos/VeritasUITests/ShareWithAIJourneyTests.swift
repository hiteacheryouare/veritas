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
		XCTAssertTrue(app.staticTexts["- Corner Cafe"].waitForExistence(timeout: 5))
		attachScreenshot(of: app, named: "share-with-ai")

		app.checkBoxes["shareWithAI.hidePayees"].click()
		XCTAssertTrue(app.staticTexts["- Payee 1"].waitForExistence(timeout: 5))
		XCTAssertFalse(app.staticTexts["- Corner Cafe"].exists)

		app.buttons["shareWithAI.copyMarkdown"].click()
		XCTAssertTrue(app.buttons["Copied Markdown"].waitForExistence(timeout: 5))
		XCTAssertEqual(NSPasteboard.general.string(forType: .string), "# Snapshot as of \(XCUIApplication.pinnedToday)\n\n- Payee 1")

		app.buttons["shareWithAI.done"].click()
		XCTAssertTrue(preview.waitForDisappearance())
	}
}
