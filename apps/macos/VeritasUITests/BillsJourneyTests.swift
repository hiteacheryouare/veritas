import XCTest

/// Bills (R-BILL-1 to R-BILL-4, BL-6) against the stub's bills: the figures, a card for each bill, and the pay popover.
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
		XCTAssertTrue(element(app, "bills.leftToPay").waitForExistence(timeout: 5), "the figures lead the page")
		XCTAssertTrue(element(app, "bills.paid").exists)
		XCTAssertTrue(element(app, "bills.comingIn").exists)
		let car = element(app, "bill.car")
		XCTAssertTrue(car.waitForExistence(timeout: 5))
		XCTAssertTrue(element(app, "bills.needsYou").descendants(matching: .any)["bill.car"].exists, "the missed car loan needs you")
		XCTAssertTrue(car.label.contains("missed"), car.label)
		XCTAssertTrue(element(app, "bill.electric").label.contains("due today"), element(app, "bill.electric").label)
		let bills = app.screen("bills")
		XCTAssertTrue(element(app, "bill.rent").reveal(in: bills).exists)
		XCTAssertTrue(element(app, "bills.comingUp").descendants(matching: .any)["bill.rent"].exists)
		XCTAssertTrue(element(app, "paid.rent").reveal(in: bills).exists, "rent paid this month has its own card")
		XCTAssertTrue(element(app, "bill.gym").reveal(in: bills).exists, "paused bills are listed too")
		attachScreenshot(of: app, named: "bills")
	}

	@MainActor
	func testOneOffsThatHaveRunSitInACollapsedEndedSection() {
		let app = openBills()
		let ended = element(app, "bills.ended")
		XCTAssertTrue(ended.reveal(in: app.screen("bills")).waitForExistence(timeout: 5))
		XCTAssertEqual(ended.value as? String, "collapsed", "Ended starts collapsed")
		XCTAssertTrue(ended.label.contains("2"), "it counts the ended one-offs: \(ended.label)")
		XCTAssertFalse(element(app, "bill.gym-fee").exists)
		XCTAssertTrue(element(app, "bill.gym").reveal(in: app.screen("bills")).exists, "a paused recurring bill stays on the page")
		ended.click()
		XCTAssertTrue(element(app, "bill.gym-fee").reveal(in: app.screen("bills")).waitForExistence(timeout: 5))
		XCTAssertTrue(element(app, "bill.amazon-order").reveal(in: app.screen("bills")).exists)
		attachScreenshot(of: app, named: "bills-ended")
		ended.click()
		XCTAssertTrue(element(app, "bill.gym-fee").waitForDisappearance())
	}

	@MainActor
	func testPaidWithAnEditedAmount() {
		let app = openBills()
		app.buttons["bill.electric.markPaid"].click()
		let popover = element(app, "popover.billPay")
		XCTAssertTrue(popover.waitForExistence(timeout: 5))
		let markPaid = popover.buttons["bill.electric.pay.confirm"]
		XCTAssertEqual(markPaid.label, "Mark Paid")
		let field = popover.textFields["amountField"]
		XCTAssertTrue(field.waitForExistence(timeout: 5))
		XCTAssertEqual(field.value as? String, "90.00", "opens on the scheduled amount")
		let focused = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasKeyboardFocus == true"), object: field)
		XCTAssertEqual(XCTWaiter().wait(for: [focused], timeout: 5), .completed, "the amount takes the keys as the popover opens")
		field.typeKey("a", modifierFlags: .command)
		field.typeText("93.41")
		attachScreenshot(of: app, named: "paying")
		markPaid.click()
		XCTAssertTrue(popover.waitForDisappearance())
		let paid = element(app, "paid.electric")
		XCTAssertTrue(paid.reveal(in: app.screen("bills")).waitForExistence(timeout: 5), "paid, so it has a card in Paid")
		XCTAssertTrue(paid.label.contains("93.41"), paid.label)
		XCTAssertFalse(element(app, "bills.needsYou").descendants(matching: .any)["bill.electric"].exists, "and no longer needs you")
		let electric = element(app, "bill.electric")
		XCTAssertTrue(waitUntil { electric.label.contains("Dec 15") }, electric.label)
	}

	@MainActor
	func testPayingEverythingThatNeedsYouEmptiesTheLane() {
		let app = openBills()
		let lane = element(app, "bills.needsYou")
		XCTAssertTrue(lane.waitForExistence(timeout: 5))
		for id in ["car", "electric"] {
			app.buttons["bill.\(id).markPaid"].click()
			let confirm = app.buttons["bill.\(id).pay.confirm"]
			XCTAssertTrue(confirm.waitForExistence(timeout: 5))
			confirm.click()
			XCTAssertTrue(confirm.waitForDisappearance())
		}
		XCTAssertTrue(lane.waitForDisappearance(), "an empty lane isn't shown")
		attachScreenshot(of: app, named: "bills-caught-up")
	}

	@MainActor
	func testSkip() {
		let app = openBills()
		let music = element(app, "bill.music")
		XCTAssertTrue(music.waitForExistence(timeout: 5))
		app.menuButtons["bill.music.more"].click()
		app.menuItems["Skip Once"].click()
		XCTAssertTrue(waitUntil { music.label.contains("Dec 15") }, "skipped to its next date: \(music.label)")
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
		element(app, "bill.phone").reveal(in: app.screen("bills")).click()
		let sheet = element(app, "sheet.billEditor")
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		XCTAssertFalse(sheet.staticTexts["billEditor.customRule"].exists, "every part of Phone's rule is editable")
		XCTAssertEqual(sheet.textFields["billEditor.extra.condition.0.value"].value as? String, "PHONE CO")
		XCTAssertEqual(sheet.textFields["billEditor.extra.action.0.value"].value as? String, " (phone)")

		// Extra settings sit below the editor's fold, and a click that misses the card closes it.
		let form = sheet.scrollViews.firstMatch
		sheet.buttons["billEditor.extra.addCondition"].reveal(in: form).click()
		let field = sheet.popUpButtons["billEditor.extra.condition.1.field"]
		XCTAssertTrue(field.waitForExistence(timeout: 5))
		field.reveal(in: form).click()
		app.menuItems["amount (outflow)"].click()
		let warning = sheet.descendants(matching: .any)["billEditor.extra.condition.1.warning"]
		XCTAssertTrue(warning.waitForExistence(timeout: 5), "no payment is both 45.00 and 0.00 out")
		attachScreenshot(of: app, named: "bill-extra-warning")
		sheet.buttons["billEditor.extra.condition.1.remove"].reveal(in: form).click()
		XCTAssertTrue(warning.waitForDisappearance())

		let value = sheet.textFields["billEditor.extra.condition.0.value"]
		value.reveal(in: form).click()
		value.typeKey("a", modifierFlags: .command)
		value.typeText("PHONE COMPANY")
		sheet.buttons["billEditor.save"].click()
		XCTAssertTrue(sheet.waitForDisappearance())

		element(app, "bill.phone").reveal(in: app.screen("bills")).click()
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		XCTAssertEqual(sheet.textFields["billEditor.extra.condition.0.value"].value as? String, "PHONE COMPANY", "the edit was saved")
	}

	@MainActor
	func testABillWithSettingsVeritasCantEditSaysSo() {
		let app = openBills()
		element(app, "bill.rent").reveal(in: app.screen("bills")).click()
		let sheet = element(app, "sheet.billEditor")
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		let badge = sheet.staticTexts["billEditor.customRule"]
		XCTAssertTrue(badge.exists)
		XCTAssertEqual(badge.value as? String, "Some of this bill's settings can't be edited here.", "a Text's words are its value on macOS")
		XCTAssertFalse(sheet.descendants(matching: .any)["billEditor.extras"].exists)
	}

	@MainActor
	func testPausingThenResuming() {
		let app = openBills()
		let rent = element(app, "bill.rent")
		XCTAssertTrue(rent.waitForExistence(timeout: 5))
		rent.reveal(in: app.screen("bills")).rightClick()
		contextItem(app, "Pause")?.click()
		let resume = app.buttons["bill.rent.resume"]
		XCTAssertTrue(resume.reveal(in: app.screen("bills")).waitForExistence(timeout: 5), "paused bills move to their own section with Resume")
		XCTAssertTrue(rent.label.contains("Paused"), rent.label)
		resume.reveal(in: app.screen("bills")).click()
		XCTAssertTrue(resume.waitForDisappearance())
		XCTAssertTrue(rent.reveal(in: app.screen("bills"), below: false).waitForExistence(timeout: 5), "back in Coming up")
		XCTAssertTrue(waitUntil { rent.label.contains("Dec 15") }, rent.label)
	}

	@MainActor
	func testAReadOnlyBillShowsItsNextDateAndHasNoEditItem() {
		let app = openBills()
		let insurance = element(app, "bill.insurance").reveal(in: app.screen("bills"))
		XCTAssertTrue(insurance.waitForExistence(timeout: 5))
		XCTAssertTrue(insurance.label.hasPrefix("Car insurance, 610.00"), insurance.label)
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
		let paycheck = element(app, "bill.paycheck").reveal(in: app.screen("bills"))
		XCTAssertTrue(paycheck.waitForExistence(timeout: 5))
		XCTAssertTrue(paycheck.label.contains("expected"), paycheck.label)
		XCTAssertEqual(app.buttons["bill.electric.markPaid"].label, "Mark Paid…")
		app.menuButtons["bill.paycheck.more"].click()
		app.menuItems["Mark Received…"].click()
		let markReceived = app.buttons["bill.paycheck.pay.confirm"]
		XCTAssertTrue(markReceived.waitForExistence(timeout: 5))
		XCTAssertEqual(markReceived.label, "Mark Received")
		app.buttons["bill.paycheck.pay.cancel"].click()
		XCTAssertTrue(markReceived.waitForDisappearance())
	}

	@MainActor
	func testACardsMenuPostsForTheOccurrenceDateOrToday() {
		let app = openBills()
		app.menuButtons["bill.car.more"].click()
		XCTAssertNotNil(contextItem(app, "Post for Nov 12"))
		XCTAssertNotNil(contextItem(app, "Post Today"))
		XCTAssertNil(contextItem(app, "Post Now"))
		app.typeKey(.escape, modifierFlags: [])
	}

	@MainActor
	private func openBills() -> XCUIApplication {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		app.typeKey("3", modifierFlags: .command)
		XCTAssertTrue(app.screen("bills").waitForExistence(timeout: 5))
		XCTAssertTrue(element(app, "bill.car").waitForExistence(timeout: 5))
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
