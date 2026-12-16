import XCTest

/// D85 part 2b: another Mac's save reloads the budget, but never while the
/// person is typing in a popover the window owns. The stub stands in for the
/// other Mac through Darwin notifications (`StubOtherMac`).
final class DocumentReloadHoldJourneyTests: XCTestCase {
	private static let otherMacSaved = "app.veritas.uitest.otherMacSaved"
	private static let reloadAsked = "app.veritas.uitest.reloadAsked"

	override func setUp() {
		continueAfterFailure = false
	}

	@MainActor
	func testAnotherMacsSaveWaitsForTheNewGroupPopoverThenReloadsOnceItCloses() {
		let app = XCUIApplication.veritas(stub: "open", ["-VeritasStubOtherMacSaves", "YES"])
		XCTAssertTrue(app.buttons["envelope.groceries.budgeted"].waitForExistence(timeout: 10))
		let budget = app.screen("budget")
		let newGroup = app.buttons["budget.newGroup"]
		for _ in 0..<6 where !newGroup.isHittable {
			budget.scroll(byDeltaX: 0, deltaY: -600)
		}
		XCTAssertTrue(newGroup.isHittable, "scrolled to New group")
		newGroup.click()
		let name = app.textFields["namePrompt.name"]
		XCTAssertTrue(name.waitForExistence(timeout: 5))
		name.typeText("Kids")

		let asked = XCTDarwinNotificationExpectation(notificationName: Self.reloadAsked)
		CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(Self.otherMacSaved as CFString), nil, nil, true)
		wait(for: [asked], timeout: 10)

		XCTAssertTrue(name.exists, "the popover stays open through the other Mac's save")
		XCTAssertEqual(name.value as? String, "Kids", "with what was typed in it")
		let otherMacsAccount = app.descendants(matching: .any)["sidebar.account.othermac"]
		XCTAssertFalse(otherMacsAccount.exists, "the reload waits for the popover")
		attachScreenshot(of: app, named: "reload-held-for-popover")

		app.typeKey(.escape, modifierFlags: [])
		XCTAssertTrue(name.waitForDisappearance())
		XCTAssertTrue(otherMacsAccount.waitForExistence(timeout: 10), "the held reload ran once the popover closed")
		XCTAssertTrue(app.screen("budget").exists, "back where it was")
	}
}
