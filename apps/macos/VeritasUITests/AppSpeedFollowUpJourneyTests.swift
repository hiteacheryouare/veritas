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
		XCTAssertTrue(picker.menuItems["Bills"].waitForExistence(timeout: 5))
		XCTAssertFalse(picker.menuItems["Goals"].exists, "the Go menu in the menu bar still lists Goals, so look only in the picker")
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
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		app.typeKey("7", modifierFlags: .command)
		XCTAssertTrue(app.screen("forecast").waitForExistence(timeout: 5))
		let explainer = app.descendants(matching: .any).matching(identifier: "explainer")
			.matching(NSPredicate(format: "label BEGINSWITH %@ OR value BEGINSWITH %@", "The line is where", "The line is where")).firstMatch
		XCTAssertTrue(explainer.waitForExistence(timeout: 10))
		// About 250 characters of caption text can't fit on one line of a page about 1,000 points wide.
		XCTAssertGreaterThan(explainer.frame.height, 20, "the text isn't clipped to a line")
		attachScreenshot(of: app, named: "explainer")
	}

	@MainActor
	func testSidebarIconsStayPutWhilePagesChange() {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		let bills = app.sidebar("bills")
		let goals = app.sidebar("goals")
		let billsBefore = bills.frame
		let goalsBefore = goals.frame
		for key in ["2", "3", "1", "3"] {
			app.typeKey(key, modifierFlags: .command)
			XCTAssertEqual(goals.frame, goalsBefore, "grievance 10: sidebar rows don't move on a page change")
			// The current row's fill joins its accessibility frame, so the current row is held to its center line.
			XCTAssertEqual(bills.frame.midY, billsBefore.midY, "grievance 10: the current row stays on its line")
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
		app.sidebar("reports").click()
		app.reportTile("wrapped").click()
		app.buttons["wrapped.watch.2026"].click()
		let calendar = app.descendants(matching: .any)["wrapped.calendar"].firstMatch
		for _ in 0..<20 where !calendar.exists {
			app.typeKey(.rightArrow, modifierFlags: [])
		}
		XCTAssertTrue(calendar.waitForExistence(timeout: 5))
		XCTAssertGreaterThan(calendar.frame.height, 60)
		attachScreenshot(of: app, named: "wrapped-calendar")
	}

	/// Settings live in one place for every window, so a change made in one
	/// shows in the others without reopening them.
	@MainActor
	func testADateFormatChosenInOneWindowShowsInTheOther() {
		let app = openChecking()
		let first = app.windows.firstMatch
		let isoDate = NSPredicate(format: "identifier BEGINSWITH 'register.row.' AND label MATCHES %@", "^\\d{4}-\\d{2}-\\d{2},.*")
		XCTAssertEqual(first.tables["register.table"].descendants(matching: .any).matching(isoDate).count, 0)
		openSecondWindow(app)
		app.typeKey(",", modifierFlags: .command)
		XCTAssertTrue(app.screen("settings").waitForExistence(timeout: 5))
		app.buttons["settings.group.dates"].click()
		app.popUpButtons["settings.dateFormat"].click()
		app.menuItems["2026-12-16"].click()
		app.buttons["settings.close"].click()
		let older = app.windows.element(boundBy: 1)
		let rows = older.tables["register.table"].descendants(matching: .any).matching(isoDate)
		XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5), "the first window's register reads the new format")
		attachScreenshot(of: app, named: "date-format-across-windows")
	}

	@MainActor
	func testDenseChosenInOneWindowTightensTheOther() {
		let app = XCUIApplication.veritas(stub: "open")
		let groceries = app.descendants(matching: .any)["envelope.groceries"]
		XCTAssertTrue(groceries.waitForExistence(timeout: 10))
		let before = groceries.frame.height
		openSecondWindow(app)
		app.typeKey(",", modifierFlags: .command)
		XCTAssertTrue(app.screen("settings").waitForExistence(timeout: 5))
		app.buttons["settings.group.budget"].click()
		app.checkBoxes["settings.dense"].click()
		app.buttons["settings.close"].click()
		let older = app.windows.element(boundBy: 1).descendants(matching: .any)["envelope.groceries"]
		let shrank = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in older.frame.height < before }, object: nil)
		XCTAssertEqual(XCTWaiter().wait(for: [shrank], timeout: 5), .completed, "the first window's rows are dense too")
	}

	@MainActor
	private func openSecondWindow(_ app: XCUIApplication) {
		let file = app.menuBars.menuBarItems["File"]
		file.click()
		file.menuItems["New Window"].click()
		let two = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == 2"), object: app.windows)
		XCTAssertEqual(XCTWaiter().wait(for: [two], timeout: 10), .completed, "a second window opens")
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
