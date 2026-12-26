import XCTest

/// Magic Money's Suggestions: paste an AI's reply, decide each change on its
/// own, and turn on access for other AI apps in Connect.
final class SuggestionsJourneyTests: XCTestCase {
	override func setUp() {
		continueAfterFailure = false
	}

	@MainActor
	private func openSuggestions(pasting text: String) -> XCUIApplication {
		NSPasteboard.general.clearContents()
		NSPasteboard.general.setString(text, forType: .string)
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		app.sidebar("magicMoney").click()
		XCTAssertTrue(app.screen("magicMoney").waitForExistence(timeout: 5))
		app.descendants(matching: .any)["magicMoney.tabs"].buttons["Suggestions"].click()
		XCTAssertTrue(app.descendants(matching: .any)["magicMoney.suggestions"].firstMatch.waitForExistence(timeout: 5))
		return app
	}

	@MainActor
	func testPastingAReplyAndApprovingOneChange() {
		let app = openSuggestions(pasting: "proposal")
		XCTAssertTrue(app.descendants(matching: .any)["suggestions.empty"].waitForExistence(timeout: 5))
		app.buttons["suggestions.paste"].click()

		let approve = app.buttons["suggestion.approve.c1"]
		XCTAssertTrue(approve.waitForExistence(timeout: 5))
		XCTAssertTrue(app.buttons["suggestion.approve.c2"].exists, "each change has its own button")
		attachScreenshot(of: app, named: "suggestions")
		approve.click()

		XCTAssertTrue(app.staticTexts["suggestion.state.c1"].waitForExistence(timeout: 5))
		XCTAssertEqual(app.text(of: app.staticTexts["suggestion.state.c1"]), "Approved")
		XCTAssertFalse(approve.exists)
		XCTAssertTrue(app.buttons["suggestion.approve.c2"].exists, "the other change still waits")
	}

	@MainActor
	func testTheMagicMoneyMenuPastesAReplyFromAnyScreen() {
		NSPasteboard.general.clearContents()
		NSPasteboard.general.setString("proposal", forType: .string)
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		app.menuBars.menuBarItems["Magic Money"].click()
		app.menuItems["Paste an AI Reply"].click()
		XCTAssertTrue(app.buttons["suggestion.approve.c1"].waitForExistence(timeout: 5), "Suggestions opened and read the clipboard")
	}

	@MainActor
	func testAnOutOfDateChangeNeedsAnApplyAnywayClick() {
		let app = openSuggestions(pasting: "stale proposal")
		app.buttons["suggestions.paste"].click()
		let approve = app.buttons["suggestion.approve.c1"]
		XCTAssertTrue(approve.waitForExistence(timeout: 5))
		approve.click()

		let apply = app.buttons["Approve Anyway"]
		XCTAssertTrue(apply.waitForExistence(timeout: 5))
		XCTAssertFalse(app.staticTexts["suggestion.state.c1"].exists, "the first click applied nothing")
		attachScreenshot(of: app, named: "suggestions-stale")
		apply.click()
		XCTAssertTrue(app.staticTexts["suggestion.state.c1"].waitForExistence(timeout: 5))
		XCTAssertEqual(app.text(of: app.staticTexts["suggestion.state.c1"]), "Approved")
	}

	@MainActor
	func testTurningAccessForOtherAIAppsOnAndOffInConnect() {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		app.menuBars.menuBarItems["Magic Money"].click()
		app.menuItems["Connect an AI App"].click()
		XCTAssertTrue(app.descendants(matching: .any)["magicMoney.connect"].firstMatch.waitForExistence(timeout: 5))

		let toggle = app.checkBoxes["settings.bridge"]
		XCTAssertTrue(toggle.waitForExistence(timeout: 5))
		XCTAssertFalse(app.descendants(matching: .any)["settings.bridge.snippet"].exists, "off by default")
		toggle.click()
		XCTAssertTrue(app.descendants(matching: .any)["settings.bridge.snippet"].waitForExistence(timeout: 5))
		XCTAssertTrue(app.staticTexts["No AI app has read this budget yet."].exists)
		attachScreenshot(of: app, named: "connect-ai-apps")

		toggle.click()
		let confirm = app.buttons["Turn Off"]
		XCTAssertTrue(confirm.waitForExistence(timeout: 5))
		confirm.click()
		XCTAssertTrue(app.descendants(matching: .any)["settings.bridge.snippet"].waitForDisappearance())
	}

	@MainActor
	func testSettingsKeepsTheSwitchAndLeadsToConnect() {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		app.screen("budget").click()
		app.typeKey(",", modifierFlags: .command)
		XCTAssertTrue(app.screen("settings").waitForExistence(timeout: 5))
		app.buttons["settings.group.magicMoney"].click()
		XCTAssertTrue(app.checkBoxes["settings.bridge"].waitForExistence(timeout: 5))
		app.buttons["settings.bridge.setUp"].click()
		XCTAssertTrue(app.descendants(matching: .any)["magicMoney.connect"].firstMatch.waitForExistence(timeout: 5))
	}
}
