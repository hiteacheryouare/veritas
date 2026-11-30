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

	/// Fred: on a read-only budget the offer still shows and can be reviewed,
	/// but Apply stays disabled instead of failing in the core.
	@MainActor
	func testAReadOnlyBudgetCanReviewTheUpgradeButNotApplyIt() {
		let app = XCUIApplication.veritas(stub: "empty", ["-VeritasUpgradeOffer", "YES", "-VeritasStubReadOnly", "trackingBudget"])
		let importButton = app.buttons["importFromActual"]
		XCTAssertTrue(importButton.waitForExistence(timeout: 10))
		importButton.click()
		let showMe = app.buttons["upgrade.showMe"]
		XCTAssertTrue(showMe.waitForExistence(timeout: 10))
		showMe.click()
		let review = app.buttons["upgrade.review"]
		XCTAssertTrue(review.waitForExistence(timeout: 5))
		review.click()
		let selectSuggested = app.buttons["upgrade.selectSuggested"]
		XCTAssertTrue(selectSuggested.waitForExistence(timeout: 5))
		selectSuggested.click()
		app.buttons["upgrade.continue"].click()
		let apply = app.buttons["upgrade.apply"]
		XCTAssertTrue(apply.waitForExistence(timeout: 5))
		XCTAssertFalse(apply.isEnabled, "Apply is off on a read-only budget")
		attachScreenshot(of: app, named: "upgrade-read-only")
	}
}
