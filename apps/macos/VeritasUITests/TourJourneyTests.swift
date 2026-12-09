import XCTest

/// The coach marks after onboarding (D79): To Budget, the month stepper and
/// Move budget, all on the Budget screen. Skip or Done ends them for good.
/// Help › Show the tour again replays them.
final class TourJourneyTests: XCTestCase {
	override func setUp() {
		continueAfterFailure = false
	}

	@MainActor
	func testTheTourWalksEveryStepAfterTheFirstBudgetOpens() {
		let app = XCUIApplication.veritas(stub: "empty", ["-VeritasTour", "YES"])
		let importButton = app.buttons["importFromActual"]
		XCTAssertTrue(importButton.waitForExistence(timeout: 10))
		importButton.click()

		let card = app.groups["tour.card"]
		XCTAssertTrue(card.waitForExistence(timeout: 10), "the tour starts once the budget is open")
		let bodies = ["To Budget is the money", "Switch months here", "Move budget shifts money"]
		for (index, body) in bodies.enumerated() {
			let position = "\(index + 1) of 3"
			XCTAssertTrue(waitForPosition(position, in: app), "step \(index + 1)")
			XCTAssertTrue(app.screen("budget").exists, "every step is on the Budget screen")
			XCTAssertEqual(app.buttons["tour.back"].isEnabled, index > 0)
			let spoken = app.groups.matching(NSPredicate(format: "label BEGINSWITH %@", "Tour, step \(index + 1) of 3. "))
			XCTAssertEqual(spoken.count, 1, "VoiceOver finds the step once")
			let spokenAgain = card.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Tour, step \(index + 1) of 3."))
			XCTAssertEqual(spokenAgain.count, 0, "no text inside the card repeats the step's label")
			XCTAssertEqual(card.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", body)).count, 0, "the card's body isn't read a second time")
			attachScreenshot(of: app, named: "tour-\(index + 1)")
			if index == 1 {
				app.buttons["tour.back"].click()
				XCTAssertTrue(waitForPosition("1 of 3", in: app), "Back returns a step")
				card.typeKey(.return, modifierFlags: [])
				XCTAssertTrue(waitForPosition("2 of 3", in: app), "Return is Next")
				card.typeKey("[", modifierFlags: .command)
				XCTAssertTrue(waitForPosition("1 of 3", in: app), "⌘[ is Back while the card has focus")
				card.typeKey(.return, modifierFlags: [])
				XCTAssertTrue(waitForPosition("2 of 3", in: app))
			}
			let next = app.buttons["tour.next"]
			XCTAssertTrue([next.title, next.label].contains(index == bodies.count - 1 ? "Done" : "Next"))
			next.click()
		}
		XCTAssertTrue(card.waitForDisappearance(), "Done ends the tour")

		app.menuBars.menuBarItems["Help"].click()
		app.menuItems["Show the tour again"].click()
		XCTAssertTrue(waitForPosition("1 of 3", in: app), "Show the tour again replays it from the start")
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 5))
		card.typeKey(.escape, modifierFlags: [])
		XCTAssertTrue(card.waitForDisappearance(), "Esc is Skip")
	}

	@MainActor
	func testSkipEndsTheTourForGood() {
		let app = XCUIApplication.veritas(stub: "open", ["-VeritasTour", "YES"])
		let card = app.groups["tour.card"]
		XCTAssertTrue(card.waitForExistence(timeout: 10))
		app.buttons["tour.next"].click()
		XCTAssertTrue(waitForPosition("2 of 3", in: app))
		app.buttons["tour.skip"].click()
		XCTAssertTrue(card.waitForDisappearance())

		app.menuBars.menuBarItems["File"].click()
		app.menuItems["Close Budget"].click()
		let importButton = app.buttons["importFromActual"]
		XCTAssertTrue(importButton.waitForExistence(timeout: 10))
		importButton.click()
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		XCTAssertFalse(card.waitForExistence(timeout: 3), "a skipped tour doesn't come back when another budget opens")
	}

	@MainActor
	private func waitUntil(timeout: TimeInterval = 5, _ condition: @escaping () -> Bool) -> Bool {
		let met = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
		return XCTWaiter().wait(for: [met], timeout: timeout) == .completed
	}

	@MainActor
	private func waitForPosition(_ position: String, in app: XCUIApplication) -> Bool {
		let card = app.groups["tour.card"]
		let shown = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND label BEGINSWITH %@", "Tour, step \(position). "), object: card)
		return XCTWaiter().wait(for: [shown], timeout: 15) == .completed
	}
}
