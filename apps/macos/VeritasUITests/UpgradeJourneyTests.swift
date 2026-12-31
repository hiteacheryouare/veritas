import XCTest

/// What an import can set up is the last page before the budget opens (MIG-1.1), and the tour comes after it.
/// Every other journey launches with the page off.
final class UpgradeJourneyTests: XCTestCase {
	override func setUp() {
		continueAfterFailure = false
	}

	@MainActor
	func testAnImportEndsOnThePageAndTheTourComesAfterSkip() {
		let app = XCUIApplication.veritas(stub: "empty", ["-VeritasTour", "YES", "-VeritasUpgradeOffer", "YES"])
		app.startBudget(from: "importFromActual")
		app.saveNewBudget()

		let skip = app.buttons["upgrade.skip"]
		XCTAssertTrue(skip.waitForExistence(timeout: 10), "the page shows once the budget is saved")
		XCTAssertTrue(app.buttons["upgrade.apply"].exists)
		let card = app.groups["tour.card"]
		XCTAssertFalse(card.exists, "the tour waits for the page")
		attachScreenshot(of: app, named: "upgrade-page")

		skip.click()
		XCTAssertTrue(skip.waitForDisappearance(), "Skip leaves the page")
		XCTAssertTrue(card.waitForExistence(timeout: 10), "the tour comes after it")
		app.buttons["tour.skip"].click()
		XCTAssertTrue(card.waitForDisappearance())
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10), "and the window is usable")
		XCTAssertFalse(app.buttons["upgrade.apply"].exists, "nothing asks again")
	}

	@MainActor
	func testSettingUpOpensTheBudget() {
		let app = XCUIApplication.veritas(stub: "empty", ["-VeritasUpgradeOffer", "YES"])
		app.startBudget(from: "importFromActual")
		app.saveNewBudget()

		let setUp = app.buttons["upgrade.apply"]
		XCTAssertTrue(setUp.waitForExistence(timeout: 10), "the page")
		setUp.click()
		XCTAssertTrue(setUp.waitForDisappearance())
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
	}

	/// The core never offers the upgrade on a read-only budget, and File's
	/// item is disabled there, so the list can't open at all.
	@MainActor
	func testAReadOnlyImportGetsNoOffer() {
		let app = XCUIApplication.veritas(stub: "empty", ["-VeritasUpgradeOffer", "YES", "-VeritasStubReadOnly", "trackingBudget"])
		app.startBudget(from: "importFromActual")
		app.saveNewBudget()
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		XCTAssertFalse(app.buttons["upgrade.skip"].exists, "no page on a read-only budget")
		app.menuBars.menuBarItems["Budget"].click()
		XCTAssertFalse(app.menuBars.menuItems["Upgrade to Veritas Features…"].isEnabled)
		app.typeKey(.escape, modifierFlags: [])
		attachScreenshot(of: app, named: "upgrade-read-only")
	}
}
