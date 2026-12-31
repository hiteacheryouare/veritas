import XCTest

/// Launch, the first screen, import, then the sidebar and every global shortcut.
final class ShellJourneyTests: XCTestCase {
	override func setUp() {
		continueAfterFailure = false
	}

	@MainActor
	func testFirstLaunchShowsTheFirstScreenWithImportFromActual() {
		let app = XCUIApplication.veritas(stub: "empty")
		XCTAssertTrue(app.screen("importFrom").waitForExistence(timeout: 10))
		XCTAssertTrue(app.buttons["importFromActual"].isEnabled)
		XCTAssertFalse(app.sidebar("budget").exists)
		attachScreenshot(of: app, named: "first-screen")
	}

	@MainActor
	func testImportThenNavigateWithTheSidebarAndShortcuts() {
		let app = XCUIApplication.veritas(stub: "empty")
		app.startBudget(from: "importFromActual")
		app.saveNewBudget()

		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		XCTAssertTrue(app.sidebar("account.checking").exists)
		attachScreenshot(of: app, named: "budget")

		app.sidebar("bills").click()
		XCTAssertTrue(app.screen("bills").waitForExistence(timeout: 5))
		app.sidebar("account.checking").click()
		XCTAssertTrue(registerOpens("Checking", in: app))
		app.sidebar("reports").click()
		XCTAssertTrue(app.screen("dashboard").waitForExistence(timeout: 5))
		app.reportRow("netProfit").click()
		XCTAssertTrue(app.screen("netProfit").waitForExistence(timeout: 5))
		attachScreenshot(of: app, named: "net-profit")
		app.sidebar("settings").click()
		XCTAssertTrue(app.screen("settings").waitForExistence(timeout: 5))
		app.typeKey(.escape, modifierFlags: [])
		XCTAssertTrue(app.screen("settings").waitForDisappearance())

		// The Wallet is second since 51e21d72e. Reports opens the dashboard, and ⌘8 opens Forecast.
		let digits = ["1": "budget", "2": "wallet", "3": "accounts", "4": "bills", "5": "automations", "6": "goals", "7": "dashboard", "8": "forecast", "9": "magicMoney"]
		for (digit, screen) in digits.sorted(by: { $0.key < $1.key }) {
			app.typeKey(digit, modifierFlags: .command)
			XCTAssertTrue(app.screen(screen).waitForExistence(timeout: 5), "⌘\(digit) → \(screen)")
		}
	}

	/// For the pictures: with the list scrolled partway, no row can be read behind Settings or the budget's name.
	@MainActor
	func testTheSidebarScrolledPartwayInLightAndDark() {
		for appearance in ["light", "dark"] {
			let app = XCUIApplication.veritas(stub: "open", ["-appearance", appearance])
			XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
			let list = app.outlines.firstMatch, row = app.sidebar("account.checking")
			XCTAssertTrue(list.waitForExistence(timeout: 5) && row.exists)
			let start = row.frame.minY
			list.scroll(byDeltaX: 0, deltaY: -45)
			if row.frame.minY == start { list.scroll(byDeltaX: 0, deltaY: 45) }
			XCTAssertLessThan(row.frame.minY, start, "the list moved up")
			XCTAssertTrue(app.sidebar("settings").isHittable)
			attachScreenshot(of: app, named: "sidebar-scrolled-\(appearance)")
			app.terminate()
		}
	}

	@MainActor
	func testCommandPaletteFindsAScreenAndAnAccount() {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		app.screen("budget").click()

		let field = app.openPalette()
		app.typeText("sank")
		attachScreenshot(of: app, named: "palette-over-to-budget")
		app.typeText("\r")
		XCTAssertTrue(app.screen("sankey").waitForExistence(timeout: 5))
		XCTAssertTrue(field.waitForDisappearance())

		app.buttons["toolbar.goToAnything"].click()
		app.paletteFieldTakingKeys()
		// 24e863847 renamed the stub's Visa account to Credit card.
		app.typeText("credit")
		XCTAssertEqual(field.value as? String, "credit", "Go to Anything takes the keys as it opens")
		attachScreenshot(of: app, named: "palette")
		app.typeKey(.downArrow, modifierFlags: [])
		app.typeKey(.upArrow, modifierFlags: [])
		app.typeKey(.return, modifierFlags: [])
		XCTAssertTrue(registerOpens("Credit card", in: app))

		app.typeKey("k", modifierFlags: .command)
		XCTAssertTrue(field.waitForExistence(timeout: 5))
		app.typeKey(.escape, modifierFlags: [])
		XCTAssertTrue(field.waitForDisappearance())

		app.openPalette()
		app.typeText("move\r")
		XCTAssertTrue(app.descendants(matching: .any)["sheet.moveMoney"].waitForExistence(timeout: 5))
	}

	@MainActor
	func testShortcutsAddATransactionFindAndToggleDense() {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		app.screen("budget").click()

		app.typeKey("n", modifierFlags: .command)
		let sheet = app.descendants(matching: .any)["sheet.transaction"]
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		XCTAssertTrue(sheet.staticTexts["Add transaction"].exists)
		app.typeKey(.escape, modifierFlags: [])
		XCTAssertTrue(sheet.waitForDisappearance())

		app.sidebar("account.checking").click()
		XCTAssertTrue(registerOpens("Checking", in: app))
		app.typeKey("f", modifierFlags: .command)
		let search = app.textFields["register.search"]
		XCTAssertTrue(search.waitForExistence(timeout: 5))
		app.typeText("gro")
		XCTAssertEqual(search.value as? String, "gro", "⌘F puts the keys in the register's search")
		app.typeKey("1", modifierFlags: .command)
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 5))

		let more = app.menuButtons["toolbar.more"]
		XCTAssertTrue(more.exists)
		let before = denseValue(in: app)
		app.typeKey("d", modifierFlags: [.command, .shift])
		XCTAssertNotEqual(denseValue(in: app), before, "the shortcut flips the toggle the More menu shows")

		app.typeKey("4", modifierFlags: .command)
		XCTAssertTrue(app.screen("bills").waitForExistence(timeout: 5))
		XCTAssertFalse(more.exists)
	}

	/// Dense lives in the toolbar's More menu. A menu item's checkmark isn't
	/// readable from XCUITest, so this checks the item is there, then reads the
	/// same switch in Settings, Budget screen.
	@MainActor
	private func denseValue(in app: XCUIApplication) -> Int? {
		app.menuButtons["toolbar.more"].click()
		XCTAssertTrue(app.menuItems["toolbar.dense"].waitForExistence(timeout: 5), "Dense rows is in the More menu")
		app.typeKey(.escape, modifierFlags: [])
		app.typeKey(",", modifierFlags: .command)
		XCTAssertTrue(app.screen("settings").waitForExistence(timeout: 5))
		app.buttons["settings.group.budget"].click()
		let dense = app.checkBoxes["settings.dense"]
		XCTAssertTrue(dense.waitForExistence(timeout: 5))
		let value = dense.value as? Int
		app.buttons["settings.close"].click()
		XCTAssertTrue(app.screen("settings").waitForDisappearance())
		return value
	}

	@MainActor
	func testTheOpenBudgetSheetKeepsDeleteBehindItsMoreMenu() {
		let app = XCUIApplication.veritas(stub: "empty", ["-VeritasOpenOther", "Household.veritas"])
		XCTAssertTrue(app.buttons["newBudget"].waitForExistence(timeout: 10))
		app.typeKey("o", modifierFlags: .command)
		let sheet = app.descendants(matching: .any)["sheet.openBudget"]
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		sheet.buttons["openBudget.openOther"].click()
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))

		app.typeKey("o", modifierFlags: .command)
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		XCTAssertTrue(sheet.descendants(matching: .any)["openBudget.Household"].waitForExistence(timeout: 5))
		XCTAssertFalse(sheet.buttons["openBudget.delete"].exists, "Delete isn't on the sheet itself")
		sheet.menuButtons["openBudget.more"].click()
		let delete = app.menuItems["openBudget.delete"]
		XCTAssertTrue(delete.waitForExistence(timeout: 5))
		XCTAssertTrue(delete.isEnabled, "the first budget is selected")
		app.typeKey(.escape, modifierFlags: [])
	}

	/// The register is one screen for every account, so the window title says which one opened.
	@MainActor
	private func registerOpens(_ account: String, in app: XCUIApplication) -> Bool {
		let register = app.screen("register")
		guard register.waitForExistence(timeout: 5) else { return false }
		// The window title isn't the account's name on its own, so the register names itself.
		let titled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", account), object: register)
		return XCTWaiter().wait(for: [titled], timeout: 5) == .completed
	}
}
