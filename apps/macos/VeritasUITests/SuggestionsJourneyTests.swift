import XCTest

/// Magic Money's Suggestions: paste an AI's reply, decide each change on its
/// own, and turn on access for AI apps, which always asks first.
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
		XCTAssertTrue(app.buttons["shareWithAI.pasteReply"].waitForExistence(timeout: 5))
		return app
	}

	/// What was decided is under Earlier, which starts closed.
	@MainActor
	private func assertEarlier(_ app: XCUIApplication, _ change: String, says state: String) {
		let earlier = app.buttons["suggestions.earlier"]
		XCTAssertTrue(earlier.waitForExistence(timeout: 5))
		let outcome = app.staticTexts["suggestion.state.\(change)"]
		if !outcome.exists { earlier.click() }
		XCTAssertTrue(outcome.waitForExistence(timeout: 5))
		XCTAssertEqual(app.text(of: outcome), state)
	}

	/// The consent dialog, up to its Allow Access.
	@MainActor
	private func allowAccess(_ app: XCUIApplication) {
		let allow = app.buttons["bridge.consent.allow"]
		XCTAssertTrue(allow.waitForExistence(timeout: 5), "turning access on asks first")
		allow.click()
	}

	@MainActor
	func testPastingAReplyAndApprovingOneChange() {
		let app = openSuggestions(pasting: "proposal")
		app.buttons["shareWithAI.pasteReply"].click()

		let approve = app.buttons["suggestion.approve.c1"]
		XCTAssertTrue(approve.waitForExistence(timeout: 5))
		XCTAssertTrue(app.buttons["suggestion.approve.c2"].exists, "each change has its own button")
		attachScreenshot(of: app, named: "suggestions")
		approve.click()

		XCTAssertTrue(approve.waitForNonExistence(timeout: 5))
		XCTAssertTrue(app.buttons["suggestion.approve.c2"].exists, "the other change still waits")
		assertEarlier(app, "c1", says: "Approved")
	}

	@MainActor
	func testOneButtonApprovesTheCheckedChangesOfAGroup() {
		let app = openSuggestions(pasting: "proposal, together")
		app.buttons["shareWithAI.pasteReply"].click()

		let approve = app.buttons["suggestion.approveGroup.c1"]
		XCTAssertTrue(approve.waitForExistence(timeout: 5))
		XCTAssertEqual(approve.label, "Approve 2 changes")
		XCTAssertFalse(app.buttons["suggestion.approve.c1"].exists, "one button covers both")
		attachScreenshot(of: app, named: "suggestions-group")
		app.checkBoxes["suggestion.check.c2"].click()
		let one = app.buttons.matching(NSPredicate(format: "identifier == %@ AND label == %@", "suggestion.approveGroup.c1", "Approve 1 change")).firstMatch
		XCTAssertTrue(one.waitForExistence(timeout: 5))
		one.click()

		XCTAssertTrue(app.buttons["suggestion.approve.c2"].waitForExistence(timeout: 5), "the one that wasn't checked waits on a card of its own")
		XCTAssertTrue(app.buttons["toast.undo"].waitForExistence(timeout: 5))
		assertEarlier(app, "c1", says: "Approved")
	}

	@MainActor
	func testDismissingEverythingInAReplyAsksFirstAndUndoes() {
		let app = openSuggestions(pasting: "proposal")
		app.buttons["shareWithAI.pasteReply"].click()
		let dismissAll = app.buttons["suggestions.dismissAll.proposal-1"]
		XCTAssertTrue(dismissAll.waitForExistence(timeout: 5))
		dismissAll.click()
		let confirm = app.buttons["suggestions.dismissAll.confirm"]
		XCTAssertTrue(confirm.waitForExistence(timeout: 5))
		// The page behind a dialog is hidden from accessibility, so it's read again once the dialog is cancelled.
		app.buttons["takeover.cancel"].click()
		XCTAssertTrue(confirm.waitForDisappearance())
		XCTAssertTrue(app.buttons["suggestion.approve.c1"].waitForExistence(timeout: 5), "asking dismisses nothing")
		XCTAssertTrue(app.buttons["suggestion.approve.c2"].exists, "asking dismisses nothing")
		dismissAll.click()
		XCTAssertTrue(confirm.waitForExistence(timeout: 5))
		confirm.click()
		XCTAssertTrue(app.buttons["suggestion.approve.c1"].waitForNonExistence(timeout: 5))
		XCTAssertTrue(app.buttons["toast.undo"].waitForExistence(timeout: 5))
		assertEarlier(app, "c2", says: "Dismissed")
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
		app.buttons["shareWithAI.pasteReply"].click()
		let approve = app.buttons["suggestion.approve.c1"]
		XCTAssertTrue(approve.waitForExistence(timeout: 5))
		approve.click()

		let apply = app.buttons["Approve Anyway"]
		XCTAssertTrue(apply.waitForExistence(timeout: 5))
		XCTAssertFalse(app.buttons["suggestions.earlier"].exists, "the first click applied nothing")
		attachScreenshot(of: app, named: "suggestions-stale")
		apply.click()
		assertEarlier(app, "c1", says: "Approved")
	}

	@MainActor
	func testTurningAccessForAIAppsOnAsksFirstAndOff() {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		app.menuBars.menuBarItems["Magic Money"].click()
		app.menuItems["Connect an AI App"].click()
		XCTAssertTrue(app.descendants(matching: .any)["magicMoney.connect"].firstMatch.waitForExistence(timeout: 5))

		let toggle = app.checkBoxes["settings.bridge"]
		XCTAssertTrue(toggle.waitForExistence(timeout: 5))
		let copyPrompt = app.buttons["settings.bridge.copyPrompt"]
		XCTAssertFalse(copyPrompt.exists, "off by default")
		toggle.click()
		XCTAssertTrue(app.buttons["bridge.consent.allow"].waitForExistence(timeout: 5), "turning access on asks first")
		attachScreenshot(of: app, named: "connect-consent")
		app.typeKey(.return, modifierFlags: [])
		XCTAssertTrue(app.buttons["bridge.consent.allow"].waitForNonExistence(timeout: 5), "Return is Cancel")
		XCTAssertFalse(copyPrompt.exists, "and leaves access off")

		toggle.click()
		allowAccess(app)
		XCTAssertTrue(copyPrompt.waitForExistence(timeout: 5))
		XCTAssertTrue(app.staticTexts["No AI app has read this budget yet."].exists)
		attachScreenshot(of: app, named: "connect-ai-apps")

		toggle.click()
		let confirm = app.buttons["Turn Off"]
		XCTAssertTrue(confirm.waitForExistence(timeout: 5))
		confirm.click()
		XCTAssertTrue(copyPrompt.waitForNonExistence(timeout: 5))
	}

	@MainActor
	func testSettingsKeepsTheSwitchAndLeadsToConnect() {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		app.screen("budget").click()
		app.typeKey(",", modifierFlags: .command)
		XCTAssertTrue(app.screen("settings").waitForExistence(timeout: 5))
		app.buttons["settings.group.magicMoney"].click()
		let toggle = app.checkBoxes["settings.bridge"]
		XCTAssertTrue(toggle.waitForExistence(timeout: 5))
		toggle.click()
		let cancel = app.buttons["bridge.consent.cancel"]
		XCTAssertTrue(cancel.waitForExistence(timeout: 5), "Settings asks too")
		cancel.click()
		XCTAssertTrue(cancel.waitForNonExistence(timeout: 5))
		app.buttons["settings.bridge.setUp"].click()
		XCTAssertTrue(app.descendants(matching: .any)["magicMoney.connect"].firstMatch.waitForExistence(timeout: 5))
	}
}
