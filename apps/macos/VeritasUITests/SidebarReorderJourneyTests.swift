import XCTest

/// Sections move in the sidebar itself: dragged, or from a row's right-click
/// menu, and the order is the one Settings › Sidebar shows.
final class SidebarReorderJourneyTests: XCTestCase {
	override func setUp() {
		continueAfterFailure = false
	}

	private func isAbove(_ upper: XCUIElement, _ lower: XCUIElement) -> Bool {
		upper.exists && lower.exists && upper.frame.midY < lower.frame.midY
	}

	private func eventually(_ condition: () -> Bool) -> Bool {
		for _ in 0..<50 {
			if condition() { return true }
			RunLoop.current.run(until: Date().addingTimeInterval(0.1))
		}
		return false
	}

	@MainActor
	func testDraggingASectionMovesItAndSettingsFollows() {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		let goals = app.sidebar("goals")
		let budget = app.sidebar("budget")
		XCTAssertTrue(isAbove(budget, goals))

		// A drop on a row's upper half lands above it. A quick drag drops before the list takes it.
		goals.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
			.click(forDuration: 0.6, thenDragTo: budget.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)), withVelocity: .slow, thenHoldForDuration: 0.6)
		XCTAssertTrue(eventually { isAbove(goals, budget) }, "Goals dropped on Budget lands above it")
		attachScreenshot(of: app, named: "sidebar-dragged")

		app.typeKey("1", modifierFlags: .command)
		XCTAssertTrue(app.screen("goals").waitForExistence(timeout: 5), "⌘1 follows the new order")

		app.typeKey(",", modifierFlags: .command)
		XCTAssertTrue(app.screen("settings").waitForExistence(timeout: 5))
		app.buttons["settings.group.sidebar"].click()
		let up = app.buttons["settings.sidebar.goals.up"]
		XCTAssertTrue(up.waitForExistence(timeout: 5))
		XCTAssertFalse(up.isEnabled, "Settings shows Goals first too")
	}

	@MainActor
	func testARowsMenuMovesAndHidesItAndTheViewMenuBringsItBack() {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		let bills = app.sidebar("bills")
		let accounts = app.sidebar("accounts")
		XCTAssertTrue(isAbove(accounts, bills))

		bills.rightClick()
		app.menuItems["Move Up"].click()
		XCTAssertTrue(eventually { isAbove(bills, accounts) }, "Move Up steps over Accounts")

		bills.rightClick()
		app.menuItems["Hide from Sidebar"].click()
		XCTAssertTrue(bills.waitForNonExistence(timeout: 5))

		app.menuBars.menuBarItems["View"].click()
		let sidebarMenu = app.menuBars.menuItems["Sidebar"]
		XCTAssertTrue(sidebarMenu.waitForExistence(timeout: 5))
		sidebarMenu.hover()
		sidebarMenu.menuItems["Bills"].click()
		XCTAssertTrue(bills.waitForExistence(timeout: 5), "View › Sidebar shows it again")
		XCTAssertTrue(isAbove(bills, accounts), "in the place it had")
	}
}
