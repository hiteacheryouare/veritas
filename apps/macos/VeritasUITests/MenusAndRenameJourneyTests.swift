import XCTest

/// The menu bar and the inline menus as a person reaches for them: File ›
/// Rename Budget… on a real file, View › Sidebar, ⌘F, ⌘K's New bill, the
/// Import and Export submenus, and the ⋯ menus on rows.
final class MenusAndRenameJourneyTests: XCTestCase {
	override func setUp() {
		continueAfterFailure = false
	}

	private func waitUntil(_ condition: @escaping () -> Bool) -> Bool {
		let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
		return XCTWaiter().wait(for: [expectation], timeout: 10) == .completed
	}

	@MainActor
	private func isAbove(_ upper: XCUIElement, _ lower: XCUIElement) -> Bool {
		upper.exists && lower.exists && upper.frame.midY < lower.frame.midY
	}

	@MainActor
	private func menuItem(_ app: XCUIApplication, _ menu: String, _ item: String) -> XCUIElement {
		app.menuBars.menuBarItems[menu].click()
		return app.menuBars.menuItems[item]
	}

	@MainActor
	func testFileRenameBudgetRefusesATakenNameThenRenames() {
		let app = XCUIApplication()
		app.launchArguments = ["-ApplePersistenceIgnoreState", "YES", "-VeritasRealCore", "YES"]
		app.launch()
		XCTAssertTrue(app.buttons["newBudget"].waitForExistence(timeout: 10))
		app.buttons["newBudget"].click()
		app.createBudgetThroughOnboarding(named: "Household", account: "Everyday", balance: "100", asksAboutFolder: true)
		let switcher = app.descendants(matching: .any)["budgetSwitcher"]
		XCTAssertTrue(waitUntil { app.text(of: switcher).contains("Household") })
		switcher.click()
		switcher.menuItems["New Budget…"].click()
		app.createBudgetThroughOnboarding(named: "Cabin", account: "Cabin checking", balance: "100", asksAboutFolder: false)
		XCTAssertTrue(waitUntil { app.text(of: switcher).contains("Cabin") })

		let rename = menuItem(app, "File", "Rename Budget…")
		XCTAssertTrue(rename.isEnabled)
		rename.click()
		let field = app.textFields["budgetSwitcher.nameField"]
		XCTAssertTrue(field.waitForExistence(timeout: 5), "File › Rename Budget… turns the name into a field")
		field.typeKey("a", modifierFlags: .command)
		field.typeText("household\r")
		let taken = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "already a file named", "already a file named")).firstMatch
		XCTAssertTrue(taken.waitForExistence(timeout: 5), "a name only differing in case from Household is taken")
		attachScreenshot(of: app, named: "rename-taken")
		app.typeKey(.return, modifierFlags: [])
		XCTAssertTrue(waitUntil { app.text(of: switcher).contains("Cabin") }, "nothing was renamed: \(app.text(of: switcher))")

		menuItem(app, "File", "Rename Budget…").click()
		XCTAssertTrue(field.waitForExistence(timeout: 5))
		field.typeKey("a", modifierFlags: .command)
		field.typeText("Lake house.veritas\r")
		XCTAssertTrue(waitUntil { app.text(of: switcher).contains("Lake house") }, app.text(of: switcher))
		XCTAssertFalse(app.text(of: switcher).contains(".veritas"), "a typed extension isn't part of the name: \(app.text(of: switcher))")

		app.menuBars.menuBarItems["File"].click()
		let openRecent = app.menuBars.menuItems["Open Recent"]
		openRecent.hover()
		XCTAssertTrue(openRecent.menuItems.matching(NSPredicate(format: "title BEGINSWITH %@", "Household")).firstMatch.waitForExistence(timeout: 5))
		XCTAssertFalse(openRecent.menuItems.matching(NSPredicate(format: "title BEGINSWITH %@", "Cabin")).firstMatch.exists, "Cabin was renamed, not copied")
		app.typeKey(.escape, modifierFlags: [])
	}

	@MainActor
	func testViewSidebarMovesThePageYouAreOnAndResetPutsItBack() {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		let bills = app.sidebar("bills")
		let accounts = app.sidebar("accounts")
		bills.click()
		XCTAssertTrue(app.screen("bills").waitForExistence(timeout: 5))
		XCTAssertTrue(isAbove(accounts, bills))

		app.typeKey(.upArrow, modifierFlags: [.command, .option])
		XCTAssertTrue(waitUntil { self.isAbove(bills, accounts) }, "⌥⌘↑ moves Bills, the page on screen, above Accounts")
		app.screen("bills").click()
		app.typeKey("3", modifierFlags: .command)
		XCTAssertTrue(app.screen("accounts").waitForExistence(timeout: 5), "⌘3 follows the new order")

		app.typeKey(",", modifierFlags: .command)
		XCTAssertTrue(app.screen("settings").waitForExistence(timeout: 5))
		app.buttons["settings.group.sidebar"].click()
		let billsUp = app.buttons["settings.sidebar.bills.up"]
		let accountsUp = app.buttons["settings.sidebar.accounts.up"]
		XCTAssertTrue(billsUp.waitForExistence(timeout: 5))
		XCTAssertTrue(isAbove(billsUp, accountsUp), "Settings › Sidebar lists Bills above Accounts too")
		app.menuBars.menuBarItems["View"].click()
		app.menuBars.menuItems["Sidebar"].hover()
		XCTAssertFalse(app.menuBars.menuItems["Move Section Up"].isEnabled, "on Settings there's no section to move")
		app.typeKey(.escape, modifierFlags: [])
		// One Esc may close the whole menu, and another would close Settings.
		if app.menuBars.menuItems["Move Section Up"].isHittable {
			app.typeKey(.escape, modifierFlags: [])
		}
		XCTAssertTrue(app.screen("settings").exists, "Settings stays open behind the menu")

		app.menuBars.menuBarItems["View"].click()
		let sidebarMenu = app.menuBars.menuItems["Sidebar"]
		sidebarMenu.hover()
		sidebarMenu.menuItems["Reset Sidebar Order"].click()
		XCTAssertTrue(waitUntil { self.isAbove(accountsUp, billsUp) }, "Settings follows the reset")
		app.menuBars.menuBarItems["View"].click()
		sidebarMenu.hover()
		XCTAssertFalse(sidebarMenu.menuItems["Reset Sidebar Order"].isEnabled, "nothing left to reset")
		app.typeKey(.escape, modifierFlags: [])
	}

	@MainActor
	func testFindFocusesTheRegisterSearchAndIsOffWhereThereIsNothingToSearch() {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		XCTAssertFalse(menuItem(app, "Edit", "Find").isEnabled, "the Budget screen has no list to search")
		app.typeKey(.escape, modifierFlags: [])

		app.sidebar("account.checking").click()
		let search = app.searchFields["register.search"].exists ? app.searchFields["register.search"] : app.textFields["register.search"]
		XCTAssertTrue(search.waitForExistence(timeout: 5))
		app.typeKey("f", modifierFlags: .command)
		app.typeText("Corner")
		XCTAssertTrue(waitUntil { (search.value as? String)?.contains("Corner") == true }, "⌘F put the typing in the register's search: \(String(describing: search.value))")
		attachScreenshot(of: app, named: "find-in-register")
	}

	@MainActor
	func testNewBillFromTheCommandPaletteOpensTheBillEditor() {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		app.screen("budget").click()
		app.openPalette()
		app.typeText("new bill\r")
		let editor = app.descendants(matching: .any)["sheet.billEditor"]
		XCTAssertTrue(editor.waitForExistence(timeout: 5), "the real editor, not a placeholder")
		XCTAssertEqual(app.text(of: editor.textFields["billEditor.name"]), "", "a new bill, not an existing one")
		editor.buttons["billEditor.cancel"].click()
		XCTAssertTrue(editor.waitForDisappearance())
		XCTAssertTrue(app.screen("bills").waitForExistence(timeout: 5), "on Bills, under the editor")
	}

	@MainActor
	func testImportAndExportSubmenusListEveryFormat() {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		for item in ["From Actual…", "From YNAB…", "CSV from Another App…", "Saved CSV Mappings…"] {
			XCTAssertTrue(app.fileMenuItem("Import", item).exists, item)
			app.typeKey(.escape, modifierFlags: [])
			app.typeKey(.escape, modifierFlags: [])
		}
		for item in ["To Actual…", "JSON…", "CSV…", "YNAB CSV…", "OFX…"] {
			let choice = app.fileMenuItem("Export", item)
			XCTAssertTrue(choice.isEnabled, item)
			app.typeKey(.escape, modifierFlags: [])
			app.typeKey(.escape, modifierFlags: [])
		}
	}

	@MainActor
	func testEveryKindOfRowHasAMoreMenu() {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		func more(_ prefix: String) -> XCUIElement {
			app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@ AND identifier ENDSWITH '.more'", prefix)).firstMatch
		}

		let head = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'group.' AND NOT identifier ENDSWITH '.more'")).firstMatch
		XCTAssertTrue(head.waitForExistence(timeout: 5))
		head.hover()
		let group = more("group.")
		XCTAssertTrue(group.waitForExistence(timeout: 5), "a group's ⋯ shows on hover")
		group.click()
		XCTAssertTrue(app.menuItems["Rename Group…"].waitForExistence(timeout: 5))
		app.typeKey(.escape, modifierFlags: [])

		app.descendants(matching: .any)["envelope.groceries"].hover()
		let envelope = more("envelope.")
		XCTAssertTrue(envelope.waitForExistence(timeout: 5), "an envelope's ⋯ shows on hover")
		envelope.click()
		XCTAssertTrue(app.menuItems.firstMatch.waitForExistence(timeout: 5), "the envelope's ⋯ opens its menu")
		app.typeKey(.escape, modifierFlags: [])

		app.sidebar("accounts").click()
		let account = more("account.")
		XCTAssertTrue(account.waitForExistence(timeout: 5))
		account.click()
		XCTAssertTrue(app.menuItems.firstMatch.waitForExistence(timeout: 5), "the account's ⋯ opens its menu")
		app.typeKey(.escape, modifierFlags: [])

		app.sidebar("bills").click()
		let bill = more("bill.")
		XCTAssertTrue(bill.waitForExistence(timeout: 5))
		bill.click()
		XCTAssertTrue(app.menuItems.firstMatch.waitForExistence(timeout: 5), "the bill's ⋯ opens its menu")
		attachScreenshot(of: app, named: "bill-more-menu")
		app.typeKey(.escape, modifierFlags: [])
	}
}
