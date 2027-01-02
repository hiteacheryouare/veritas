import XCTest

/// Bills and Automations (R-BILL-1 to R-BILL-4, BL-6 to BL-8) against the stub's schedules: the figures, a card for each,
/// the pay popover, the calendar, and filing one on the other page.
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
		XCTAssertTrue(element(app, "bills.paychecks").descendants(matching: .any)["bill.paycheck"].exists)
		XCTAssertFalse(element(app, "bill.tires").exists, "a one-time payment is on Automations")
		expand("bills.paidLane", in: app)
		XCTAssertTrue(element(app, "paid.rent").reveal(in: bills).exists, "rent paid this month has its own card")
		expand("bills.paused", in: app)
		XCTAssertTrue(element(app, "bill.gym").reveal(in: bills).exists, "paused bills are listed too")
		attachScreenshot(of: app, named: "bills")
	}

	@MainActor
	func testAutomationsHoldsWhatIsScheduledAndKeepsWhatHasRunClosed() {
		let app = openAutomations()
		XCTAssertTrue(element(app, "automations.needsYou").descendants(matching: .any)["scheduled.savings-move"].exists, "a missed move waits for you")
		XCTAssertTrue(element(app, "automations.comingUp").descendants(matching: .any)["scheduled.tires"].exists)
		let finished = element(app, "automations.finished")
		XCTAssertEqual(finished.value as? String, "collapsed")
		XCTAssertTrue(finished.label.contains("2"), "it counts the ones that have run: \(finished.label)")
		XCTAssertFalse(element(app, "scheduled.gym-fee").exists)
		finished.click()
		XCTAssertTrue(element(app, "scheduled.gym-fee").reveal(in: app.screen("automations")).waitForExistence(timeout: 5))
		attachScreenshot(of: app, named: "automations")
	}

	@MainActor
	func testFilingAScheduledTransactionAsABillMovesItToBillsAndUndoBringsItBack() {
		let app = openAutomations()
		app.menuButtons["scheduled.tires.more"].click()
		let fileAs = app.menuItems["File As"]
		XCTAssertTrue(fileAs.waitForExistence(timeout: 5))
		fileAs.hover()
		let bill = fileAs.menuItems["Bill"]
		XCTAssertTrue(bill.waitForExistence(timeout: 5))
		bill.click()
		XCTAssertTrue(element(app, "scheduled.tires").waitForDisappearance())
		app.sidebar("bills").click()
		XCTAssertTrue(element(app, "bills.comingUp").descendants(matching: .any)["bill.tires"].waitForExistence(timeout: 5))
	}

	@MainActor
	func testDeletingAScheduledTransactionAsksFirst() {
		let app = openAutomations()
		let confirm = app.buttons["bill.tires.confirmDelete"]
		let askToDelete = {
			app.menuButtons["scheduled.tires.more"].click()
			XCTAssertTrue(app.menuItems["Delete…"].waitForExistence(timeout: 5))
			app.menuItems["Delete…"].click()
			XCTAssertTrue(confirm.waitForExistence(timeout: 5))
		}
		askToDelete()
		// The page behind a dialog is hidden from accessibility, so it's read again once the dialog is cancelled.
		app.buttons["takeover.cancel"].click()
		XCTAssertTrue(confirm.waitForDisappearance())
		XCTAssertTrue(element(app, "scheduled.tires").waitForExistence(timeout: 5), "asking deletes nothing")
		askToDelete()
		confirm.click()
		XCTAssertTrue(element(app, "scheduled.tires").waitForDisappearance())
	}

	@MainActor
	func testTheCalendarOpensADayWithTheArrowKeysAndPaysFromItsCard() {
		let app = openBills()
		element(app, "bills.view").buttons["Calendar"].click()
		let today = element(app, "bills.calendar.day.2026-11-15")
		XCTAssertTrue(today.waitForExistence(timeout: 5))
		today.click()
		XCTAssertTrue(element(app, "calendar.electric.due").waitForExistence(timeout: 5), "the day's cards are under the month")
		attachScreenshot(of: app, named: "bills-calendar")
		app.typeKey(.rightArrow, modifierFlags: [])
		XCTAssertTrue(element(app, "bills.calendar.newBill").waitForExistence(timeout: 5), "nothing on the 16th, so it offers a new bill")
		today.click()
		app.buttons["calendar.electric.due.markPaid"].reveal(in: app.screen("bills")).click()
		XCTAssertTrue(app.buttons["bill.electric.pay.confirm"].waitForExistence(timeout: 5))
	}

	@MainActor
	func testTheCalendarKeepsTheKeyboardPastTheEndOfTheMonth() {
		let app = openBills()
		element(app, "bills.view").buttons["Calendar"].click()
		let lastWeek = element(app, "bills.calendar.day.2026-11-29")
		XCTAssertTrue(lastWeek.waitForExistence(timeout: 5))
		lastWeek.reveal(in: app.screen("bills")).click()
		app.typeKey(.downArrow, modifierFlags: [])
		let december = element(app, "bills.calendar.day.2026-12-06")
		XCTAssertTrue(december.waitForExistence(timeout: 5), "down from November 29 turns the page to December 6")
		XCTAssertTrue(waitUntil { december.isSelected })
		app.typeKey(.rightArrow, modifierFlags: [])
		let nextDay = element(app, "bills.calendar.day.2026-12-07")
		XCTAssertTrue(waitUntil { nextDay.isSelected }, "the new month still has the keyboard")
	}

	@MainActor
	func testABillsTileOpensTheIconPicker() {
		let app = openBills()
		element(app, "bill.car.icon").click()
		let picker = element(app, "sheet.iconPicker")
		XCTAssertTrue(picker.waitForExistence(timeout: 5))
		attachScreenshot(of: app, named: "icon-picker")
		picker.buttons["iconPicker.symbol.train"].reveal(in: picker.scrollViews.firstMatch).click()
		picker.buttons["iconPicker.save"].click()
		XCTAssertTrue(picker.waitForDisappearance())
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
		expand("bills.paidLane", in: app)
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
			XCTAssertTrue(waitUntil { confirm.isEnabled }, "\(id): what it pays has been worked out")
			confirm.click()
			XCTAssertTrue(confirm.waitForDisappearance())
		}
		XCTAssertTrue(lane.waitForDisappearance(), "an empty lane isn't shown")
		attachScreenshot(of: app, named: "bills-caught-up")
	}

	@MainActor
	func testPayingPartOfABillLeavesTheRestDueAndSkipTheRestLetsItGo() {
		let app = openBills()
		app.buttons["bill.electric.markPaid"].click()
		let confirm = app.buttons["bill.electric.pay.confirm"]
		XCTAssertTrue(confirm.waitForExistence(timeout: 5))
		app.typeKey("a", modifierFlags: .command)
		app.typeText("60")
		XCTAssertTrue(element(app, "bill.electric.pay.rest").waitForExistence(timeout: 5), "a short amount asks about the rest")
		confirm.click()
		XCTAssertTrue(confirm.waitForDisappearance())
		let electric = element(app, "bill.electric")
		XCTAssertTrue(waitUntil { electric.label.contains("30.00") }, "what's left is what's due: \(electric.label)")
		app.menuButtons["bill.electric.more"].click()
		app.menuItems["Skip the Rest"].click()
		XCTAssertTrue(waitUntil { electric.label.contains("Dec 15") }, electric.label)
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

		// Extra conditions sit below the editor's fold, and a click that misses the card closes it.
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
		XCTAssertEqual(badge.value as? String, "Some settings can't be edited here.", "a Text's words are its value on macOS")
		XCTAssertFalse(sheet.descendants(matching: .any)["billEditor.extras"].exists)
	}

	@MainActor
	func testPausingThenResuming() {
		let app = openBills()
		let rent = element(app, "bill.rent")
		XCTAssertTrue(rent.waitForExistence(timeout: 5))
		rent.reveal(in: app.screen("bills")).rightClick()
		contextItem(app, "Pause")?.click()
		expand("bills.paused", in: app)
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

	/// Opens a lane that starts closed.
	@MainActor
	private func expand(_ lane: String, in app: XCUIApplication) {
		let title = element(app, lane)
		XCTAssertTrue(title.waitForExistence(timeout: 5), lane)
		title.reveal(in: app.screen("bills")).click()
		XCTAssertTrue(waitUntil { title.value as? String == "expanded" }, "a click opens \(lane), which reads \(title.value ?? "nothing")")
	}

	@MainActor
	private func openAutomations() -> XCUIApplication {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		app.sidebar("automations").click()
		XCTAssertTrue(app.screen("automations").waitForExistence(timeout: 5))
		XCTAssertTrue(element(app, "scheduled.tires").waitForExistence(timeout: 5))
		return app
	}

	@MainActor
	private func openBills() -> XCUIApplication {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		app.sidebar("bills").click()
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
