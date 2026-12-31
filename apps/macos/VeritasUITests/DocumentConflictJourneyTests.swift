import XCTest

/// D85 Phase B part 2b: the conflict sheet, another Mac's lease and the
/// folder grant, against the stub.
final class DocumentConflictJourneyTests: XCTestCase {
	override func setUp() {
		continueAfterFailure = false
	}

	@MainActor
	func testKeepingThisMacsVersionClosesTheSheetAndTheBudgetStaysOpen() {
		let app = XCUIApplication.veritas(stub: "open", ["-VeritasStubConflict", "YES"])
		let sheet = app.descendants(matching: .any)["conflictSheet"]
		XCTAssertTrue(sheet.waitForExistence(timeout: 10))
		XCTAssertTrue(app.staticTexts["Which version of Household do you want to keep?"].exists)
		XCTAssertTrue(app.staticTexts["The version you don't keep is saved as Household (not kept, Dec 14).veritas."].exists)
		XCTAssertTrue(app.staticTexts["412 transactions"].exists)
		XCTAssertTrue(app.staticTexts["409 transactions"].exists)
		XCTAssertTrue(app.staticTexts["MacBook Air"].exists)
		attachScreenshot(of: app, named: "conflict-sheet")

		app.typeKey(.escape, modifierFlags: [])
		XCTAssertTrue(sheet.exists, "only a choice closes it")

		app.buttons["conflict.keep.thisMac"].click()
		XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 5))
	}

	@MainActor
	func testKeepingTheOtherMacsVersionClosesTheSheet() {
		let app = XCUIApplication.veritas(stub: "open", ["-VeritasStubConflict", "YES"])
		let keep = app.buttons["conflict.keep.other"]
		XCTAssertTrue(keep.waitForExistence(timeout: 10))
		keep.click()
		XCTAssertTrue(app.descendants(matching: .any)["conflictSheet"].waitForNonExistence(timeout: 5))
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 5))
	}

	@MainActor
	private func leaseButton(_ app: XCUIApplication, _ title: String) -> XCUIElement {
		app.takeoverConfirm.buttons[title]
	}

	@MainActor
	func testAnotherMacsLeaseAsksFirstAndReadOnlyIsTheDefault() {
		let app = XCUIApplication.veritas(stub: "open", ["-VeritasStubLease", "MacBook Air"])
		let readOnly = leaseButton(app, "Open Read-Only")
		XCTAssertTrue(readOnly.waitForExistence(timeout: 10))
		XCTAssertTrue(app.takeoverConfirm.staticTexts.element(matching: NSPredicate(format: "label == %@ OR value == %@", "Open this budget while it's open on MacBook Air?", "Open this budget while it's open on MacBook Air?")).exists)
		XCTAssertTrue(leaseButton(app, "Open Anyway").exists)
		attachScreenshot(of: app, named: "lease-prompt")

		app.typeKey(.return, modifierFlags: [])
		let banner = app.descendants(matching: .any)["readOnlyBanner"]
		XCTAssertTrue(banner.waitForExistence(timeout: 5))
		XCTAssertTrue(banner.staticTexts.element(matching: NSPredicate(format: "value BEGINSWITH %@", "This budget is open on another Mac")).exists)
	}

	@MainActor
	func testOpenAnywayOpensTheBudgetToEdit() {
		let app = XCUIApplication.veritas(stub: "open", ["-VeritasStubLease", "MacBook Air"])
		let anyway = leaseButton(app, "Open Anyway")
		XCTAssertTrue(anyway.waitForExistence(timeout: 10))
		anyway.click()
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 5))
		XCTAssertFalse(app.descendants(matching: .any)["readOnlyBanner"].exists)
	}

	/// Nothing asks about the folder by itself. Settings offers it for the open budget.
	@MainActor
	func testSettingsWatchesTheBudgetsFolderAfterAWrongOne() {
		let app = XCUIApplication.veritas(stub: "open", ["-VeritasStubFolderGrant", "YES", "-VeritasStubWrongFolder", "YES"])
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		app.screen("budget").click()
		app.typeKey(",", modifierFlags: .command)
		let search = app.textFields["settings.search"]
		XCTAssertTrue(search.waitForExistence(timeout: 5))
		search.click()
		search.typeText("watch folder")
		let result = app.buttons["settings.result.backups.watchFolder"]
		XCTAssertTrue(result.waitForExistence(timeout: 5))
		result.click()
		let choose = app.buttons["settings.watchFolder.choose"]
		XCTAssertTrue(choose.waitForExistence(timeout: 5))
		attachScreenshot(of: app, named: "settings-watch-folder")
		choose.click()

		XCTAssertTrue(app.staticTexts["That folder doesn't contain Household.veritas."].waitForExistence(timeout: 5))
		app.buttons["errorAlert.close"].click()
		XCTAssertTrue(app.staticTexts["That folder doesn't contain Household.veritas."].waitForNonExistence(timeout: 5))
		choose.click()
		XCTAssertTrue(choose.waitForNonExistence(timeout: 5))
		XCTAssertTrue(app.staticTexts["Watching Budgets for changes from your other Macs."].exists)
		attachScreenshot(of: app, named: "settings-watch-folder-watching")
	}

	@MainActor
	func testTheMenuItemWatchesTheFolderAtOnce() {
		let app = XCUIApplication.veritas(stub: "open", ["-VeritasStubFolderGrant", "YES"])
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		let watch = app.menuBars.menuItems["Watch Budget Folder…"]
		app.menuBars.menuBarItems["File"].click()
		XCTAssertTrue(watch.isEnabled)
		watch.click()
		app.menuBars.menuBarItems["File"].click()
		XCTAssertFalse(watch.isEnabled, "already watching")
		app.typeKey(.escape, modifierFlags: [])
	}
}
