import XCTest

/// "Upgrade to Veritas features" after an import (MIG-1.1): the tour comes
/// first, then the offer shows once, and Not Now dismisses it. Every other
/// journey launches with the offer off.
final class UpgradeJourneyTests: XCTestCase {
	override func setUp() {
		continueAfterFailure = false
	}

	@MainActor
	func testTheOfferWaitsForTheTourThenNotNowDismissesIt() {
		let app = XCUIApplication.veritas(stub: "empty", ["-VeritasTour", "YES", "-VeritasUpgradeOffer", "YES"])
		let importButton = app.buttons["importFromActual"]
		XCTAssertTrue(importButton.waitForExistence(timeout: 10))
		importButton.click()

		let card = app.groups["tour.card"]
		XCTAssertTrue(card.waitForExistence(timeout: 10), "the tour starts first")
		let showMe = app.buttons["upgrade.showMe"]
		XCTAssertFalse(showMe.exists, "the offer waits while the tour runs")
		attachScreenshot(of: app, named: "upgrade-tour-first")

		app.buttons["tour.skip"].click()
		XCTAssertTrue(card.waitForDisappearance())
		XCTAssertTrue(showMe.waitForExistence(timeout: 10), "the offer shows once the tour is skipped")
		attachScreenshot(of: app, named: "upgrade-offer")

		let notNow = app.buttons["upgrade.notNow"]
		XCTAssertTrue(notNow.exists)
		notNow.click()
		XCTAssertTrue(showMe.waitForDisappearance(), "Not Now dismisses it")
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10), "and the window is usable again")
	}

	/// The core never offers the upgrade on a read-only budget, and File's
	/// item is disabled there, so the sheet can't open at all.
	@MainActor
	func testAReadOnlyImportGetsNoOffer() {
		let app = XCUIApplication.veritas(stub: "empty", ["-VeritasUpgradeOffer", "YES", "-VeritasStubReadOnly", "trackingBudget"])
		let importButton = app.buttons["importFromActual"]
		XCTAssertTrue(importButton.waitForExistence(timeout: 10))
		importButton.click()
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		XCTAssertFalse(app.buttons["upgrade.showMe"].waitForExistence(timeout: 3), "no offer on a read-only budget")
		app.menuBars.menuBarItems["Budget"].click()
		XCTAssertFalse(app.menuBars.menuItems["Upgrade to Veritas Features…"].isEnabled)
		app.typeKey(.escape, modifierFlags: [])
		attachScreenshot(of: app, named: "upgrade-read-only")
	}
}
