import XCTest

/// Wrapped against the stub (R-WRAP-1, R-WRAP-2, design/wrapped-story.md): the
/// archive lists finished years, December adds this year's story, the story
/// moves one moment per screen by click, arrow and space and ends on Esc, a
/// share card starts without amounts, and the PDF reaches a save panel.
final class WrappedJourneyTests: XCTestCase {
	static let december = "2026-12-05"

	override func setUp() {
		continueAfterFailure = false
	}

	@MainActor
	func testOutsideDecemberTheArchiveHoldsOnlyFinishedYears() {
		let app = openWrappedPage(today: XCUIApplication.pinnedToday)
		XCTAssertTrue(app.descendants(matching: .any)["wrapped.year.2025"].waitForExistence(timeout: 5))
		XCTAssertFalse(app.descendants(matching: .any)["wrapped.current"].exists, "this year's Wrapped opens in December")
		XCTAssertFalse(app.descendants(matching: .any)["wrapped.year.2026"].exists)
		attachScreenshot(of: app, named: "wrapped-archive-november")
		app.buttons["wrapped.watch.2025"].click()
		XCTAssertTrue(app.descendants(matching: .any)["wrapped.story"].waitForExistence(timeout: 5))
		XCTAssertTrue(text(app.descendants(matching: .any)["wrapped.headline"]).contains("2025"))
	}

	@MainActor
	func testDecemberOffersThisYearsStory() {
		let app = openWrappedPage(today: Self.december)
		XCTAssertTrue(app.descendants(matching: .any)["wrapped.current"].waitForExistence(timeout: 5))
		XCTAssertTrue(app.descendants(matching: .any)["wrapped.year.2025"].exists, "past years stay below")
		attachScreenshot(of: app, named: "wrapped-archive-december")
		app.buttons["wrapped.watch.2026"].click()
		XCTAssertTrue(app.descendants(matching: .any)["wrapped.moment.opening"].waitForExistence(timeout: 5))
	}

	@MainActor
	func testTheStoryMovesOneMomentAtATimeAndEscLeaves() {
		let app = openStory()
		let previous = app.buttons["wrapped.previous"]
		XCTAssertFalse(previous.isEnabled, "the opening")
		app.buttons["wrapped.next"].click()
		XCTAssertTrue(app.descendants(matching: .any)["wrapped.moment.ledger"].waitForExistence(timeout: 5))
		XCTAssertTrue(text(app.descendants(matching: .any)["wrapped.headline"]).hasPrefix("$84,210.00"))
		attachScreenshot(of: app, named: "wrapped-ledger")
		app.typeKey(.rightArrow, modifierFlags: [])
		XCTAssertTrue(app.descendants(matching: .any)["wrapped.moment.category"].waitForExistence(timeout: 5))
		app.typeKey(" ", modifierFlags: [])
		XCTAssertTrue(app.descendants(matching: .any)["wrapped.moment.payee"].waitForExistence(timeout: 5))
		app.typeKey(.leftArrow, modifierFlags: [])
		XCTAssertTrue(app.descendants(matching: .any)["wrapped.moment.category"].waitForExistence(timeout: 5))
		app.typeKey(.escape, modifierFlags: [])
		XCTAssertTrue(app.descendants(matching: .any)["wrapped.story"].waitForDisappearance())
		XCTAssertTrue(app.screen("wrapped").exists, "back on the Wrapped page")
	}

	@MainActor
	func testTheArrowsWorkTheMomentTheStoryOpensWithoutAClick() {
		let app = openStory()
		app.typeKey(.rightArrow, modifierFlags: [])
		XCTAssertTrue(app.descendants(matching: .any)["wrapped.moment.ledger"].waitForExistence(timeout: 5))
	}

	@MainActor
	func testMenuCommandsDoNotReachThePageUnderTheStory() {
		let app = openStory()
		app.typeKey("k", modifierFlags: .command)
		XCTAssertFalse(app.descendants(matching: .any)["palette"].waitForExistence(timeout: 1), "⌘K opens nothing over a story")
		app.typeKey("3", modifierFlags: .command)
		XCTAssertTrue(app.descendants(matching: .any)["wrapped.story"].exists)
		app.typeKey(.escape, modifierFlags: [])
		XCTAssertTrue(app.screen("wrapped").waitForExistence(timeout: 5), "the page underneath didn't change")
	}

	@MainActor
	func testAClickAdvancesAndTheLastMomentEndsTheStory() {
		let app = openStory()
		let stage = app.descendants(matching: .any)["wrapped.moment.opening"]
		stage.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5)).click()
		XCTAssertTrue(app.descendants(matching: .any)["wrapped.moment.ledger"].waitForExistence(timeout: 5))
		app.typeKey(.end, modifierFlags: [])
		let lastTile = app.descendants(matching: .any)["wrapped.wall.netWorth"]
		XCTAssertTrue(lastTile.waitForExistence(timeout: 5), "End goes to the wall")
		lastTile.click()
		XCTAssertTrue(app.descendants(matching: .any)["wrapped.moment.netWorth"].waitForExistence(timeout: 5))
		app.buttons["wrapped.next"].click()
		XCTAssertTrue(app.descendants(matching: .any)["wrapped.wall"].waitForExistence(timeout: 5), "past the last moment every moment comes back on the wall")
		app.typeKey(.rightArrow, modifierFlags: [])
		XCTAssertTrue(app.descendants(matching: .any)["wrapped.story"].waitForDisappearance(), "past the wall the story is over")
	}

	/// The wall (design/layouts.md §3): every moment after the opening as a
	/// tile, a click on one turns straight to it, and Hide amounts reaches the tiles.
	@MainActor
	func testTheWallFollowsTheLastMomentAndATileReopensIt() {
		let app = openStory()
		app.typeKey(.end, modifierFlags: [])
		let wall = app.descendants(matching: .any)["wrapped.wall"]
		XCTAssertTrue(wall.waitForExistence(timeout: 5))
		XCTAssertTrue(app.staticTexts["That was 2026."].exists, "the year has no grouping separator")
		XCTAssertFalse(app.descendants(matching: .any)["wrapped.wall.opening"].exists, "the opening isn't a tile")
		for kind in ["ledger", "category", "payee", "paidDown", "shape", "quietDays", "goals", "netWorth"] {
			XCTAssertTrue(app.descendants(matching: .any)["wrapped.wall.\(kind)"].exists, kind)
		}
		XCTAssertTrue(app.descendants(matching: .any)["wrapped.credit"].exists, "the budget and the year at the foot")
		attachScreenshot(of: app, named: "wrapped-wall")
		app.buttons["wrapped.hideAmounts"].click()
		XCTAssertTrue(waitUntil { !self.text(app.descendants(matching: .any)["wrapped.wall.ledger"]).contains("$") }, "hidden amounts stay hidden on the tiles")
		app.buttons["wrapped.hideAmounts"].click()
		app.buttons["wrapped.share"].click()
		XCTAssertTrue(app.descendants(matching: .any)["wrapped.share.wall"].waitForExistence(timeout: 5), "the wall shares as one picture")
		XCTAssertEqual(app.switches["wrapped.share.amounts"].value as? Int, 0, "amounts start off")
		XCTAssertEqual(app.switches["wrapped.share.names"].value as? Int, 0, "names start off")
		app.buttons["wrapped.share.done"].click()
		XCTAssertTrue(app.descendants(matching: .any)["wrapped.share.sheet"].waitForDisappearance())
		app.descendants(matching: .any)["wrapped.wall.payee"].click()
		XCTAssertTrue(app.descendants(matching: .any)["wrapped.moment.payee"].waitForExistence(timeout: 5), "a tile reopens its moment")
		XCTAssertFalse(wall.exists)
		app.typeKey(.escape, modifierFlags: [])
		XCTAssertTrue(app.descendants(matching: .any)["wrapped.story"].waitForDisappearance())
	}

	/// Pretend it's moves only the seasonal clock, never the budget's today.
	@MainActor
	func testAPretendDateNeverMovesTheStorysYear() {
		let app = openWrappedPage(today: XCUIApplication.pinnedToday, ["-VeritasPretendDate", "2026-12-24"])
		XCTAssertFalse(app.descendants(matching: .any)["wrapped.current"].exists, "pretending it's December doesn't open this year's Wrapped")
	}

	@MainActor
	func testHideAmountsSwapsAmountsForShares() {
		let app = openStory()
		app.buttons["wrapped.next"].click()
		let headline = app.descendants(matching: .any)["wrapped.headline"]
		XCTAssertTrue(waitUntil { self.text(headline).hasPrefix("$84,210.00") }, text(headline))
		app.buttons["wrapped.hideAmounts"].click()
		XCTAssertTrue(waitUntil { self.text(headline).hasPrefix("72.9%") && !self.text(headline).contains("$") }, text(headline))
		attachScreenshot(of: app, named: "wrapped-hidden")
	}

	@MainActor
	func testAShareCardStartsWithoutAmountsOrNames() {
		let app = openStory()
		app.buttons["wrapped.next"].click()
		XCTAssertTrue(app.descendants(matching: .any)["wrapped.moment.ledger"].waitForExistence(timeout: 5))
		app.buttons["wrapped.share"].click()
		let sheet = app.descendants(matching: .any)["wrapped.share.sheet"]
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		let card = app.descendants(matching: .any)["wrapped.share.card"]
		XCTAssertTrue(card.waitForExistence(timeout: 5))
		XCTAssertFalse(card.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '$' OR value CONTAINS '$'")).firstMatch.exists, "no amount until the switch is on")
		let amounts = app.switches["wrapped.share.amounts"]
		XCTAssertEqual(amounts.value as? Int, 0)
		attachScreenshot(of: app, named: "wrapped-share-hidden")
		amounts.click()
		XCTAssertTrue(waitUntil { card.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '$84,210.00' OR value CONTAINS '$84,210.00'")).firstMatch.exists })
		attachScreenshot(of: app, named: "wrapped-share-shown")
		app.buttons["wrapped.share.save"].click()
		let panel = app.sheets.firstMatch
		XCTAssertTrue(panel.waitForExistence(timeout: 10), "the save panel")
		XCTAssertEqual(panel.textFields["saveAsNameTextField"].value as? String, "Wrapped 2026 in and out with amounts.png")
		panel.buttons["Cancel"].click()
	}

	@MainActor
	func testThePDFExportAsksForAmountsAndNamesThenOpensASavePanel() {
		let app = openStory()
		let button = app.buttons["wrapped.pdf"]
		XCTAssertTrue(button.waitForExistence(timeout: 5))
		button.click()
		XCTAssertTrue(app.descendants(matching: .any)["wrapped.pdf.sheet"].waitForExistence(timeout: 5))
		XCTAssertEqual(app.switches["wrapped.pdf.amounts"].value as? Int, 0, "amounts start off")
		XCTAssertEqual(app.switches["wrapped.pdf.names"].value as? Int, 1, "names start on")
		attachScreenshot(of: app, named: "wrapped-pdf-choice")
		app.buttons["wrapped.pdf.save"].click()
		let panel = app.sheets.firstMatch
		XCTAssertTrue(panel.waitForExistence(timeout: 10), "the save panel opens over the choice")
		XCTAssertEqual(panel.textFields["saveAsNameTextField"].value as? String, "Wrapped 2026.pdf")
		panel.buttons["Cancel"].click()
		XCTAssertTrue(panel.waitForDisappearance())
		app.switches["wrapped.pdf.names"].click()
		app.buttons["wrapped.pdf.save"].click()
		XCTAssertTrue(panel.waitForExistence(timeout: 10))
		XCTAssertEqual(panel.textFields["saveAsNameTextField"].value as? String, "Wrapped 2026 without names.pdf")
		panel.buttons["Cancel"].click()
	}

	@MainActor
	private func openWrappedPage(today: String, _ extra: [String] = []) -> XCUIApplication {
		let app = XCUIApplication.veritas(stub: "open", today: today, extra)
		XCTAssertTrue(app.buttons["envelope.groceries.budgeted"].waitForExistence(timeout: 10))
		app.sidebar("reports").click()
		app.reportTile("wrapped").click()
		XCTAssertTrue(app.screen("wrapped").waitForExistence(timeout: 5))
		return app
	}

	/// The stub's Wrapped is 2026's, watched on a December day.
	@MainActor
	private func openStory() -> XCUIApplication {
		let app = openWrappedPage(today: Self.december)
		let watch = app.buttons["wrapped.watch.2026"]
		XCTAssertTrue(watch.waitForExistence(timeout: 5))
		watch.click()
		XCTAssertTrue(app.descendants(matching: .any)["wrapped.moment.opening"].waitForExistence(timeout: 5))
		return app
	}

	/// SwiftUI puts a combined element's text in `value` rather than `label`.
	private func text(_ element: XCUIElement) -> String {
		element.label.isEmpty ? (element.value as? String ?? "") : element.label
	}

	private func waitUntil(_ condition: @escaping () -> Bool) -> Bool {
		let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
		return XCTWaiter().wait(for: [expectation], timeout: 5) == .completed
	}
}
