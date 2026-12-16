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
		XCTAssertTrue(app.staticTexts["Choose which version of Household to keep"].exists)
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

	/// A confirmation dialog's buttons don't carry their accessibility
	/// identifiers on macOS, so they're found by their titles.
	@MainActor
	private func leaseButton(_ app: XCUIApplication, _ title: String) -> XCUIElement {
		app.sheets.buttons[title]
	}

	@MainActor
	func testAnotherMacsLeaseAsksFirstAndReadOnlyIsTheDefault() {
		let app = XCUIApplication.veritas(stub: "open", ["-VeritasStubLease", "MacBook Air"])
		let readOnly = leaseButton(app, "Open Read-Only")
		XCTAssertTrue(readOnly.waitForExistence(timeout: 10))
		XCTAssertTrue(app.sheets.staticTexts.element(matching: NSPredicate(format: "label BEGINSWITH %@ OR value BEGINSWITH %@", "Open on MacBook Air since", "Open on MacBook Air since")).exists)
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

	@MainActor
	func testPickingAnotherFolderSaysSoAndAsksAgain() {
		let app = XCUIApplication.veritas(stub: "open", ["-VeritasStubFolderGrant", "YES", "-VeritasStubWrongFolder", "YES"])
		let allow = app.buttons["folderGrant.allow"]
		XCTAssertTrue(allow.waitForExistence(timeout: 10))
		XCTAssertTrue(app.staticTexts["Let Veritas watch this folder for copies made on your other Macs?"].exists)
		attachScreenshot(of: app, named: "folder-grant")
		allow.click()

		XCTAssertTrue(app.staticTexts["That folder doesn't contain Household.veritas."].waitForExistence(timeout: 5))
		app.buttons["folderGrant.allow"].click()
		XCTAssertTrue(app.buttons["folderGrant.allow"].waitForNonExistence(timeout: 5))

		app.menuBars.menuBarItems["File"].click()
		XCTAssertFalse(app.menuBars.menuItems["Watch Folder for Copies…"].isEnabled, "already watching")
		app.typeKey(.escape, modifierFlags: [])
	}

	@MainActor
	func testDontAllowLeavesTheMenuItemToAskAgain() {
		let app = XCUIApplication.veritas(stub: "open", ["-VeritasStubFolderGrant", "YES"])
		let deny = app.buttons["folderGrant.deny"]
		XCTAssertTrue(deny.waitForExistence(timeout: 10))
		deny.click()
		XCTAssertTrue(deny.waitForNonExistence(timeout: 5))

		app.menuBars.menuBarItems["File"].click()
		let watch = app.menuBars.menuItems["Watch Folder for Copies…"]
		XCTAssertTrue(watch.isEnabled)
		watch.click()
		XCTAssertTrue(app.buttons["folderGrant.allow"].waitForExistence(timeout: 5))
		app.buttons["folderGrant.allow"].click()
		XCTAssertTrue(app.buttons["folderGrant.allow"].waitForNonExistence(timeout: 5))
	}
}
