import XCTest

extension XCUIApplication {
	/// The day the stub was authored for; the app reads it instead of the clock, so no test depends on the date it runs on.
	static let pinnedToday = "2026-11-15"

	/// Launches against the in-app stub instead of the core, with no restored windows.
	static func veritas(stub: String, today: String = pinnedToday, _ extra: [String] = []) -> XCUIApplication {
		let app = XCUIApplication()
		app.launchArguments = ["-ApplePersistenceIgnoreState", "YES", "-VeritasStub", stub, "-VeritasToday", today] + extra
		app.launch()
		return app
	}

	func screen(_ id: String) -> XCUIElement {
		descendants(matching: .any)["screen.\(id)"]
	}

	func sidebar(_ id: String) -> XCUIElement {
		descendants(matching: .any)["sidebar.\(id)"]
	}

	/// The toolbar's switcher between pages that share one sidebar item, such as Bills and Rules.
	func switchPage(to title: String) {
		let page = descendants(matching: .any)["toolbar.pages"].radioButtons[title]
		XCTAssertTrue(page.waitForExistence(timeout: 5), title)
		page.click()
	}
}

extension XCUIElement {
	func waitForDisappearance(timeout: TimeInterval = 5) -> Bool {
		let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: self)
		return XCTWaiter().wait(for: [gone], timeout: timeout) == .completed
	}
}

extension XCTestCase {
	@MainActor
	/// An open menu sits outside the window, so `wholeScreen` captures it too.
	func attachScreenshot(of app: XCUIApplication, named name: String, wholeScreen: Bool = false) {
		let screenshot = wholeScreen ? XCUIScreen.main.screenshot() : app.windows.firstMatch.screenshot()
		let attachment = XCTAttachment(screenshot: screenshot)
		attachment.name = name
		attachment.lifetime = .keepAlways
		add(attachment)
	}
}
