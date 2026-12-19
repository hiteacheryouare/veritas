import XCTest

/// Bills (R-BILL-1 to R-BILL-4) against the stub's bills, after design/mockups/bills.html.
final class BillsJourneyTests: XCTestCase {
	override func setUp() {
		continueAfterFailure = false
	}

	@MainActor
	func testOpeningBillsFromTheSidebar() {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		app.sidebar("bills").click()
		XCTAssertTrue(app.screen("bills").waitForExistence(timeout: 5))
		XCTAssertTrue(element(app, "upcoming.car").waitForExistence(timeout: 5), "the missed car loan is in Upcoming")
		XCTAssertTrue(element(app, "bill.rent").exists)
		XCTAssertTrue(element(app, "bill.gym").exists, "paused bills are listed too")
		attachScreenshot(of: app, named: "bills")
	}

	@MainActor
	func testOneOffsThatHaveRunSitInACollapsedEndedSection() {
		let app = openBills()
		let ended = element(app, "bills.ended")
		XCTAssertTrue(ended.waitForExistence(timeout: 5))
		XCTAssertEqual(ended.value as? String, "collapsed", "Ended starts collapsed")
		XCTAssertTrue(ended.label.contains("2"), "it counts the ended one-offs: \(ended.label)")
		XCTAssertFalse(element(app, "bill.gym-fee").exists)
		XCTAssertTrue(element(app, "bill.gym").exists, "a paused recurring bill stays in the list")
		ended.click()
		XCTAssertTrue(element(app, "bill.gym-fee").waitForExistence(timeout: 5))
		XCTAssertTrue(element(app, "bill.amazon-order").exists)
		attachScreenshot(of: app, named: "bills-ended")
		ended.click()
		XCTAssertTrue(element(app, "bill.gym-fee").waitForDisappearance())
	}

	@MainActor
	func testPaidWithAnEditedAmount() {
		let app = openBills()
		app.buttons["upcoming.electric.paid"].click()
		let markPaid = app.buttons["upcoming.electric.markPaid"]
		XCTAssertTrue(markPaid.waitForExistence(timeout: 5))
		let field = element(app, "upcoming.electric").textFields["amountField"]
		XCTAssertTrue(field.waitForExistence(timeout: 5))
		XCTAssertEqual(field.value as? String, "90.00", "opens on the scheduled amount")
		field.typeKey("a", modifierFlags: .command)
		field.typeText("93.41")
		attachScreenshot(of: app, named: "paying")
		markPaid.click()
		XCTAssertTrue(element(app, "upcoming.electric").waitForDisappearance(), "paid, so it leaves the tray")
		let electric = element(app, "bill.electric")
		XCTAssertTrue(waitUntil { electric.label.contains("next Dec 15") }, electric.label)
	}

	@MainActor
	func testAnEmptyTrayReadsAllCaughtUp() {
		let app = openBills()
		let paid = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'upcoming.' AND identifier ENDSWITH '.paid'"))
		XCTAssertTrue(paid.firstMatch.waitForExistence(timeout: 5))
		for _ in 0..<8 where paid.count > 0 {
			paid.firstMatch.click()
			let markPaid = app.buttons.matching(NSPredicate(format: "identifier ENDSWITH '.markPaid'")).firstMatch
			XCTAssertTrue(markPaid.waitForExistence(timeout: 5))
			markPaid.click()
			XCTAssertTrue(markPaid.waitForDisappearance())
		}
		XCTAssertTrue(app.staticTexts["Nothing due in the next 7 days"].waitForExistence(timeout: 5))
		attachScreenshot(of: app, named: "bills-caught-up")
	}

	@MainActor
	func testSkip() {
		let app = openBills()
		let music = element(app, "upcoming.music")
		XCTAssertTrue(music.waitForExistence(timeout: 5))
		app.menuButtons["upcoming.music.more"].click()
		app.menuItems["Skip"].click()
		XCTAssertTrue(music.waitForDisappearance(), "skipped to its next date, past the tray's week")
	}

	@MainActor
	func testCreatingABill() {
		let app = openBills()
		app.buttons["bills.new"].click()
		let sheet = element(app, "sheet.billEditor")
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		let name = sheet.textFields["billEditor.name"]
		name.click()
		name.typeText("Water")
		let amount = sheet.textFields.matching(NSPredicate(format: "identifier IN %@", ["billEditor.amount", "amountField"])).firstMatch
		amount.click()
		amount.typeKey("a", modifierFlags: .command)
		amount.typeText("30")
		attachScreenshot(of: app, named: "new-bill")
		sheet.buttons["billEditor.save"].click()
		XCTAssertTrue(sheet.waitForDisappearance())
		let water = element(app, "bill.new-bill-1")
		XCTAssertTrue(water.waitForExistence(timeout: 5))
		XCTAssertTrue(water.label.hasPrefix("Water, 30.00"), water.label)
	}

	@MainActor
	func testABillsExtraSettingsAreEditedAndAnImpossibleAmountWarns() {
		let app = openBills()
		element(app, "bill.phone").click()
		let sheet = element(app, "sheet.billEditor")
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		XCTAssertFalse(sheet.staticTexts["billEditor.customRule"].exists, "every part of Phone's rule is editable")
		XCTAssertEqual(sheet.textFields["billEditor.extra.condition.0.value"].value as? String, "PHONE CO")
		XCTAssertEqual(sheet.textFields["billEditor.extra.action.0.value"].value as? String, " (phone)")

		sheet.buttons["billEditor.extra.addCondition"].click()
		let field = sheet.popUpButtons["billEditor.extra.condition.1.field"]
		XCTAssertTrue(field.waitForExistence(timeout: 5))
		field.click()
		app.menuItems["amount (outflow)"].click()
		let warning = sheet.descendants(matching: .any)["billEditor.extra.condition.1.warning"]
		XCTAssertTrue(warning.waitForExistence(timeout: 5), "no payment is both 45.00 and 0.00 out")
		attachScreenshot(of: app, named: "bill-extra-warning")
		sheet.buttons["billEditor.extra.condition.1.remove"].click()
		XCTAssertTrue(warning.waitForDisappearance())

		let value = sheet.textFields["billEditor.extra.condition.0.value"]
		value.click()
		value.typeKey("a", modifierFlags: .command)
		value.typeText("PHONE COMPANY")
		sheet.buttons["billEditor.save"].click()
		XCTAssertTrue(sheet.waitForDisappearance())

		element(app, "bill.phone").click()
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		XCTAssertEqual(sheet.textFields["billEditor.extra.condition.0.value"].value as? String, "PHONE COMPANY", "the edit was saved")
	}

	@MainActor
	func testABillWithSettingsVeritasCantEditSaysSo() {
		let app = openBills()
		element(app, "bill.rent").click()
		let sheet = element(app, "sheet.billEditor")
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		let badge = sheet.staticTexts["billEditor.customRule"]
		XCTAssertTrue(badge.exists)
		XCTAssertEqual(badge.value as? String, "Has settings Veritas can't edit. Kept in the export.", "a Text's words are its value on macOS")
		XCTAssertFalse(sheet.descendants(matching: .any)["billEditor.extras"].exists)
	}

	@MainActor
	func testPausingThenResuming() {
		let app = openBills()
		let rent = element(app, "bill.rent")
		XCTAssertTrue(rent.waitForExistence(timeout: 5))
		rent.rightClick()
		contextItem(app, "Pause")?.click()
		let resume = app.buttons["bill.rent.resume"]
		XCTAssertTrue(resume.waitForExistence(timeout: 5), "paused bills move to their own section with Resume")
		XCTAssertTrue(rent.label.contains("Paused"), rent.label)
		// Which way a scroll moves depends on the Mac's Natural scrolling setting, so
		// turn around if Resume went further down.
		var delta: CGFloat = -600
		for _ in 0..<6 where !resume.isHittable {
			let before = resume.frame.minY
			app.screen("bills").scroll(byDeltaX: 0, deltaY: delta)
			if resume.frame.minY > before { delta = -delta }
		}
		XCTAssertTrue(resume.isHittable, "the paused section is at the end of the list, below a short window")
		resume.click()
		XCTAssertTrue(resume.waitForDisappearance())
		XCTAssertTrue(waitUntil { rent.label.contains("next Dec 15") }, rent.label)
	}

	@MainActor
	func testAReadOnlyBillShowsItsNextDateAndHasNoEditItem() {
		let app = openBills()
		let insurance = element(app, "bill.insurance")
		XCTAssertTrue(insurance.waitForExistence(timeout: 5))
		XCTAssertTrue(insurance.label.hasPrefix("Car insurance, 610.00, Mar 8"), insurance.label)
		XCTAssertFalse(insurance.label.contains("Edit in Actual"), insurance.label)
		insurance.click()
		XCTAssertFalse(element(app, "sheet.billEditor").waitForExistence(timeout: 2), "a bill Veritas can't show doesn't open the editor")
		insurance.rightClick()
		XCTAssertNil(contextItem(app, "Edit…"))
		XCTAssertNil(contextItem(app, "Edit in Actual"), "the read-only badge already explains it")
		app.typeKey(.escape, modifierFlags: [])
	}

	@MainActor
	func testIncomeIsReceived() {
		let app = openBills()
		let received = app.buttons["upcoming.paycheck.paid"]
		XCTAssertEqual(received.label, "Received")
		XCTAssertEqual(app.buttons["upcoming.electric.paid"].label, "Paid")
		received.click()
		let markReceived = app.buttons["upcoming.paycheck.markPaid"]
		XCTAssertTrue(markReceived.waitForExistence(timeout: 5))
		XCTAssertEqual(markReceived.label, "Mark received")
		app.buttons["upcoming.paycheck.cancelPay"].click()
		XCTAssertTrue(markReceived.waitForDisappearance())
	}

	@MainActor
	func testTheTrayMenuPostsForTheOccurrenceDateOrToday() {
		let app = openBills()
		app.menuButtons["upcoming.car.more"].click()
		XCTAssertNotNil(contextItem(app, "Post for Nov 12"))
		XCTAssertNotNil(contextItem(app, "Post today"))
		XCTAssertNil(contextItem(app, "Post Now"))
		app.typeKey(.escape, modifierFlags: [])
	}

	@MainActor
	private func openBills() -> XCUIApplication {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		app.typeKey("3", modifierFlags: .command)
		XCTAssertTrue(app.screen("bills").waitForExistence(timeout: 5))
		XCTAssertTrue(element(app, "upcoming.car").waitForExistence(timeout: 5))
		return app
	}

	@MainActor
	private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
		app.descendants(matching: .any)[identifier]
	}

	@MainActor
	private func contextItem(_ app: XCUIApplication, _ title: String) -> XCUIElement? {
		app.menuItems.matching(NSPredicate(format: "title == %@", title)).allElementsBoundByIndex.first { $0.isHittable }
	}

	private func waitUntil(_ condition: @escaping () -> Bool) -> Bool {
		let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
		return XCTWaiter().wait(for: [expectation], timeout: 5) == .completed
	}
}
