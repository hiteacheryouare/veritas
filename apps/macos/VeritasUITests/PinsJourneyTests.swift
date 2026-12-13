import XCTest

/// Pinning an account or a report to the sidebar, and unpinning it again.
final class PinsJourneyTests: XCTestCase {
	override func setUp() {
		continueAfterFailure = false
	}

	@MainActor
	func testPinnedSectionAppearsOnlyOnceSomethingIsPinned() {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		XCTAssertFalse(app.sidebar("pinned").exists, "nothing pinned, no section")

		app.sidebar("account.checking").rightClick()
		app.menuItems["Pin to Sidebar"].click()
		XCTAssertTrue(app.sidebar("pinned").waitForExistence(timeout: 5))
		XCTAssertTrue(app.sidebar("pinned.account.checking").exists)
		attachScreenshot(of: app, named: "pinned-account")

		app.sidebar("pinned.account.checking").rightClick()
		app.menuItems["Unpin"].click()
		XCTAssertTrue(app.sidebar("pinned").waitForDisappearance(), "the section goes with the last pin")
	}

	@MainActor
	func testAnyReportOnTheReportsPageCanBePinnedAndOpensFromTheSidebar() {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		app.sidebar("reports").click()
		XCTAssertTrue(app.screen("dashboard").waitForExistence(timeout: 5))

		app.reportTile("sankey").rightClick()
		app.menuItems["Pin to Sidebar"].click()
		let pinned = app.sidebar("pinned.report.sankey")
		XCTAssertTrue(pinned.waitForExistence(timeout: 5))

		app.sidebar("budget").click()
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 5))
		pinned.click()
		XCTAssertTrue(app.screen("sankey").waitForExistence(timeout: 5))
		XCTAssertTrue(app.buttons["report.pin"].exists, "the report's own toolbar can unpin it")
	}

	@MainActor
	func testSwitchingBetweenTwoPinnedCardsShowsEachOne() {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		app.sidebar("reports").click()
		XCTAssertTrue(app.screen("dashboard").waitForExistence(timeout: 5))
		for card in ["worth", "salary"] {
			let widget = app.descendants(matching: .any)["widget.\(card)"]
			XCTAssertTrue(widget.waitForExistence(timeout: 5), card)
			widget.rightClick()
			app.menuItems["Pin to Sidebar"].click()
			XCTAssertTrue(app.sidebar("pinned.report.card:\(card)").waitForExistence(timeout: 5))
		}

		app.sidebar("pinned.report.card:worth").click()
		XCTAssertTrue(app.screen("cardDetail").waitForExistence(timeout: 5))
		let first = app.windows.firstMatch.title
		XCTAssertFalse(first.isEmpty)
		app.sidebar("pinned.report.card:salary").click()
		XCTAssertTrue(waitUntil { app.windows.firstMatch.title != first }, "the second pin opens its own card, not \(first)")
	}

	@MainActor
	func testPinsCanBeReorderedByDragging() {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		for account in ["checking", "visa"] {
			app.sidebar("account.\(account)").rightClick()
			app.menuItems["Pin to Sidebar"].click()
			XCTAssertTrue(app.sidebar("pinned.account.\(account)").waitForExistence(timeout: 5))
		}
		let first = app.sidebar("pinned.account.checking")
		let second = app.sidebar("pinned.account.visa")
		XCTAssertLessThan(first.frame.minY, second.frame.minY)
		// The list drops between rows and settles where the pointer rests, so the drag holds in the upper quarter of the first row.
		second.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
			forDuration: 0.5,
			thenDragTo: first.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)),
			withVelocity: .slow,
			thenHoldForDuration: 0.5
		)
		XCTAssertTrue(waitUntil { app.sidebar("pinned.account.visa").frame.minY < app.sidebar("pinned.account.checking").frame.minY })
		attachScreenshot(of: app, named: "pins-reordered")
	}

	@MainActor
	private func waitUntil(_ condition: @escaping () -> Bool) -> Bool {
		let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
		return XCTWaiter().wait(for: [expectation], timeout: 5) == .completed
	}
}
