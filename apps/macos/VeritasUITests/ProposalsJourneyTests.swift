import XCTest

/// Proposals: paste one, decide each change on its own, and turn on access for other AI apps.
final class ProposalsJourneyTests: XCTestCase {
	override func setUp() {
		continueAfterFailure = false
	}

	@MainActor
	private func openProposals(pasting text: String) -> XCUIApplication {
		NSPasteboard.general.clearContents()
		NSPasteboard.general.setString(text, forType: .string)
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		app.sidebar("proposals").click()
		XCTAssertTrue(app.screen("proposals").waitForExistence(timeout: 5))
		return app
	}

	@MainActor
	func testPastingAProposalAndApprovingOneChange() {
		let app = openProposals(pasting: "proposal")
		XCTAssertTrue(app.descendants(matching: .any)["proposals.empty"].waitForExistence(timeout: 5))
		app.buttons["proposals.paste"].click()

		let approve = app.buttons["proposal.approve.c1"]
		XCTAssertTrue(approve.waitForExistence(timeout: 5))
		XCTAssertTrue(app.buttons["proposal.approve.c2"].exists, "each change has its own button")
		attachScreenshot(of: app, named: "proposals")
		approve.click()

		XCTAssertTrue(app.staticTexts["proposal.state.c1"].waitForExistence(timeout: 5))
		XCTAssertEqual(app.text(of: app.staticTexts["proposal.state.c1"]), "Approved")
		XCTAssertFalse(approve.exists)
		XCTAssertTrue(app.buttons["proposal.approve.c2"].exists, "the other change still waits")
	}

	@MainActor
	func testAnOutOfDateChangeNeedsAnApplyAnywayClick() {
		let app = openProposals(pasting: "stale proposal")
		app.buttons["proposals.paste"].click()
		let approve = app.buttons["proposal.approve.c1"]
		XCTAssertTrue(approve.waitForExistence(timeout: 5))
		approve.click()

		let apply = app.buttons["Apply Anyway"]
		XCTAssertTrue(apply.waitForExistence(timeout: 5))
		XCTAssertFalse(app.staticTexts["proposal.state.c1"].exists, "the first click applied nothing")
		attachScreenshot(of: app, named: "proposals-stale")
		apply.click()
		XCTAssertTrue(app.staticTexts["proposal.state.c1"].waitForExistence(timeout: 5))
		XCTAssertEqual(app.text(of: app.staticTexts["proposal.state.c1"]), "Approved")
	}

	@MainActor
	func testTurningAccessForOtherAIAppsOnAndOff() {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		app.screen("budget").click()
		app.typeKey(",", modifierFlags: .command)
		XCTAssertTrue(app.screen("settings").waitForExistence(timeout: 5))
		app.buttons["settings.group.assistant"].click()

		let toggle = app.checkBoxes["settings.bridge"]
		XCTAssertTrue(toggle.waitForExistence(timeout: 5))
		XCTAssertFalse(app.descendants(matching: .any)["settings.bridge.snippet"].exists, "off by default")
		toggle.click()
		XCTAssertTrue(app.descendants(matching: .any)["settings.bridge.snippet"].waitForExistence(timeout: 5))
		XCTAssertTrue(app.staticTexts["No AI app has read this budget yet."].exists)
		attachScreenshot(of: app, named: "settings-other-ai-apps")

		toggle.click()
		let confirm = app.buttons["Turn Off"]
		XCTAssertTrue(confirm.waitForExistence(timeout: 5))
		confirm.click()
		XCTAssertTrue(app.descendants(matching: .any)["settings.bridge.snippet"].waitForDisappearance())
	}
}
