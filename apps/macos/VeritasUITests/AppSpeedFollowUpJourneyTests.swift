import XCTest

/// D1: the #233 settings once they take effect, the register's filters when
/// nothing matches, and pages that keep their place while they load.
final class AppSpeedFollowUpJourneyTests: XCTestCase {
	override func setUp() {
		continueAfterFailure = false
	}

	@MainActor
	func testHidingAccountsHidesItsRowsAndCombinedRegisters() {
		let app = XCUIApplication.veritas(stub: "open", ["-sidebar.hidden", "accounts"])
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		XCTAssertFalse(app.sidebar("accounts").exists)
		XCTAssertFalse(app.sidebar("account.checking").exists, "Ryan, 2026-12-17: the account rows go with it")
		XCTAssertFalse(app.sidebar("combined.all").exists)
		attachScreenshot(of: app, named: "accounts-hidden")
	}

	@MainActor
	func testAHiddenStartScreenOpensOnTheFirstSectionShown() {
		let app = XCUIApplication.veritas(stub: "open", ["-sidebar.startScreen", "bills", "-sidebar.hidden", "bills"])
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10), "a hidden start screen gives way to the first section shown")
		XCTAssertFalse(app.screen("bills").exists)
	}

	@MainActor
	func testTheStartScreenPickerListsOnlyShownSections() {
		let app = XCUIApplication.veritas(stub: "open", ["-sidebar.hidden", "goals"])
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		app.typeKey(",", modifierFlags: .command)
		XCTAssertTrue(app.screen("settings").waitForExistence(timeout: 5))
		app.buttons["settings.group.sidebar"].click()
		let picker = app.popUpButtons["settings.startScreen"]
		XCTAssertTrue(picker.waitForExistence(timeout: 5))
		picker.click()
		XCTAssertTrue(app.menuItems["Bills"].exists)
		XCTAssertFalse(app.menuItems["Goals"].exists)
		app.typeKey(.escape, modifierFlags: [])
	}

	@MainActor
	func testProgressBarsComeAndGoWithTheSetting() {
		let shown = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(shown.buttons["envelope.groceries.budgeted"].waitForExistence(timeout: 10))
		attachScreenshot(of: shown, named: "budget-bars-shown")
		shown.terminate()

		let hidden = XCUIApplication.veritas(stub: "open", ["-budget.showsBars", "NO"])
		XCTAssertTrue(hidden.buttons["envelope.groceries.budgeted"].waitForExistence(timeout: 10))
		attachScreenshot(of: hidden, named: "budget-bars-hidden")
	}

	@MainActor
	func testAnExplainerDrawsItsWholeText() {
		let app = XCUIApplication.veritas(stub: "open", ["-experienceLevel", "new"])
		let explainer = app.descendants(matching: .any)["explainer"].firstMatch
		XCTAssertTrue(explainer.waitForExistence(timeout: 10))
		XCTAssertGreaterThan(explainer.frame.height, 20, "the text isn't clipped to a line")
		attachScreenshot(of: app, named: "explainer")
	}

	@MainActor
	func testSidebarIconsStayPutWhilePagesChange() {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		let bills = app.sidebar("bills")
		let before = bills.frame
		for key in ["2", "3", "1", "3"] {
			app.typeKey(key, modifierFlags: .command)
			XCTAssertEqual(bills.frame, before, "grievance 10: sidebar rows don't move or redraw on a page change")
		}
		attachScreenshot(of: app, named: "sidebar-after-page-changes")
	}

	@MainActor
	func testASearchThatMatchesNothingSaysSoAndClears() {
		let app = openChecking()
		let search = app.searchFields["register.search"].exists ? app.searchFields["register.search"] : app.textFields["register.search"]
		search.click()
		search.typeText("no payee is called this\r")
		let noMatch = app.descendants(matching: .any)["register.noMatch"]
		XCTAssertTrue(noMatch.waitForExistence(timeout: 5))
		attachScreenshot(of: app, named: "register-no-match")
		app.buttons["register.noMatch.clear"].click()
		XCTAssertTrue(noMatch.waitForDisappearance())
	}

	@MainActor
	func testAStatusFilterShowsAsAChipThatClearsIt() {
		let app = openChecking()
		app.menuButtons["register.filters"].click()
		app.menuItems["Reconciled"].click()
		let chip = app.buttons["register.chip.status"]
		XCTAssertTrue(chip.waitForExistence(timeout: 5))
		attachScreenshot(of: app, named: "register-status-chip")
		chip.click()
		XCTAssertTrue(chip.waitForDisappearance())
	}

	@MainActor
	func testWrappedShowsItsMiniCalendar() {
		let app = XCUIApplication.veritas(stub: "open", today: "2026-12-10")
		XCTAssertTrue(app.buttons["envelope.groceries.budgeted"].waitForExistence(timeout: 10))
		app.sidebar("insights").click()
		app.switchPage(to: "Wrapped")
		app.buttons["wrapped.watch.2026"].click()
		let calendar = app.descendants(matching: .any)["wrapped.calendar"].firstMatch
		for _ in 0..<20 where !calendar.exists {
			app.typeKey(.rightArrow, modifierFlags: [])
		}
		XCTAssertTrue(calendar.waitForExistence(timeout: 5))
		XCTAssertGreaterThan(calendar.frame.height, 60)
		attachScreenshot(of: app, named: "wrapped-calendar")
	}

	@MainActor
	private func openChecking() -> XCUIApplication {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.buttons["envelope.groceries.budgeted"].waitForExistence(timeout: 10))
		app.sidebar("account.checking").click()
		XCTAssertTrue(app.screen("register").waitForExistence(timeout: 5))
		return app
	}
}
