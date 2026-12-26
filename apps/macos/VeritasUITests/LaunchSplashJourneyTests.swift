import XCTest

/// The launch logo (design/motion.md, launch). Every other journey launches
/// without it; these pass `-VeritasLaunchSplash YES`.
final class LaunchSplashJourneyTests: XCTestCase {
	override func setUp() {
		continueAfterFailure = false
	}

	@MainActor
	func testTheFirstLaunchDrawsOnThenLandsOnTheFirstScreen() {
		// The draw-on is nearly over by the time the app answers its first query, so it holds a few seconds.
		let app = XCUIApplication.veritas(stub: "empty", ["-VeritasLaunchSplash", "YES", "-VeritasSplashHold", "4"])
		let splash = app.descendants(matching: .any)["launchSplash"]
		XCTAssertTrue(splash.waitForExistence(timeout: 5))
		attachScreenshot(of: app, named: "launch-draw-on")
		XCTAssertFalse(app.buttons["newBudget"].exists, "the first screen's choices wait for the logo")
		XCTAssertTrue(splash.waitForDisappearance(timeout: 8))
		XCTAssertTrue(app.buttons["newBudget"].waitForExistence(timeout: 3))
		XCTAssertTrue(app.buttons["importFromActual"].exists)
		attachScreenshot(of: app, named: "launch-landed")
	}

	@MainActor
	func testTheHeldLogoStaysUpWithoutInput() {
		let app = XCUIApplication.veritas(stub: "empty", ["-VeritasLaunchSplash", "YES", "-VeritasLaunchSeen", "YES", "-VeritasSplashHold", "YES"])
		let splash = app.descendants(matching: .any)["launchSplash"]
		XCTAssertTrue(splash.waitForExistence(timeout: 5))
		XCTAssertFalse(splash.waitForDisappearance(timeout: 4), "the hold keeps the logo up, so a skip is what ends it in the tests below")
	}

	@MainActor
	func testAClickSkipsTheLogo() {
		let app = XCUIApplication.veritas(stub: "empty", ["-VeritasLaunchSplash", "YES", "-VeritasLaunchSeen", "YES", "-VeritasSplashHold", "YES"])
		let splash = app.descendants(matching: .any)["launchSplash"]
		XCTAssertTrue(splash.waitForExistence(timeout: 5))
		app.windows.firstMatch.click()
		XCTAssertTrue(splash.waitForDisappearance(timeout: 3), "a click goes straight to the window")
		XCTAssertTrue(app.buttons["newBudget"].waitForExistence(timeout: 2))
	}

	@MainActor
	func testAKeyPressSkipsTheLogo() {
		let app = XCUIApplication.veritas(stub: "empty", ["-VeritasLaunchSplash", "YES", "-VeritasSplashHold", "YES"])
		let splash = app.descendants(matching: .any)["launchSplash"]
		XCTAssertTrue(splash.waitForExistence(timeout: 5))
		app.typeKey(.space, modifierFlags: [])
		XCTAssertTrue(splash.waitForDisappearance(timeout: 3), "a key goes straight to the window")
	}

	@MainActor
	func testTheLogoCoversTheReopenThenHandsOffToTheBudget() {
		let app = XCUIApplication.veritas(stub: "open", ["-VeritasLaunchSplash", "YES", "-VeritasLaunchSeen", "YES"])
		let splash = app.descendants(matching: .any)["launchSplash"]
		XCTAssertTrue(splash.waitForExistence(timeout: 5))
		XCTAssertFalse(app.buttons["newBudget"].exists, "no first screen while the budget reopens")
		XCTAssertTrue(splash.waitForDisappearance(timeout: 8))
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 5))
		XCTAssertFalse(app.buttons["newBudget"].exists)
		// The sidebar lockup the logo lands on is decoration, hidden from
		// accessibility, so the switcher under it stands in, and the screenshot shows it.
		XCTAssertTrue(app.descendants(matching: .any)["budgetSwitcher"].waitForExistence(timeout: 2))
		attachScreenshot(of: app, named: "launch-landed-in-sidebar")
	}
}
