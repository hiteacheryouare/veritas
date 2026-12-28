import XCTest

/// The takeover dialogs as a person meets them in the window, against the stub:
/// a stray click beside a form keeps what was typed, a destructive confirm
/// holds until it is answered, the undo toast takes back the delete it names,
/// a menu key doesn't change the page behind a dialog, and the accent lasts
/// across a relaunch. Written for PR #244; not run by the agent that wrote them.
final class TakeoverJourneyTests: XCTestCase {
	override func setUp() {
		continueAfterFailure = false
	}

	// MARK: A click outside a form

	@MainActor
	func testAClickBesideAddTransactionKeepsWhatWasTyped() {
		let app = openBudget()
		app.typeKey("n", modifierFlags: .command)
		let sheet = element(app, "sheet.transaction")
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		let payee = sheet.textFields["transaction.payee"]
		payee.click()
		payee.typeText("Farmers Market")

		clickOutsideTheDialog(app)

		XCTAssertTrue(sheet.exists, "a click on the blurred page doesn't throw away a half-typed transaction")
		XCTAssertEqual(payee.value as? String, "Farmers Market")
	}

	@MainActor
	func testAClickBesideTheBillEditorKeepsItsEdits() {
		let app = openBudget()
		app.typeKey("3", modifierFlags: .command)
		XCTAssertTrue(app.screen("bills").waitForExistence(timeout: 5))
		app.buttons["bills.new"].click()
		let sheet = element(app, "sheet.billEditor")
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		let name = sheet.textFields["billEditor.name"]
		name.click()
		name.typeText("Water")

		clickOutsideTheDialog(app)

		XCTAssertTrue(sheet.exists, "the bill editor stays open with its edits")
		XCTAssertEqual(name.value as? String, "Water")
	}

	@MainActor
	func testAClickBesideMoveBudgetKeepsTheTypedAmount() {
		let app = openBudget()
		app.buttons["budget.moveBudget"].click()
		let sheet = element(app, "sheet.moveBudget")
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		let amount = sheet.textFields["amountField"]
		amount.click()
		amount.typeKey("a", modifierFlags: .command)
		amount.typeText("75")

		clickOutsideTheDialog(app)

		XCTAssertTrue(sheet.exists)
		XCTAssertEqual(amount.value as? String, "75")
	}

	@MainActor
	func testAClickBesideTheConflictSheetChangesNothing() {
		let app = XCUIApplication.veritas(stub: "open", ["-VeritasStubConflict", "YES"])
		let sheet = element(app, "conflictSheet")
		XCTAssertTrue(sheet.waitForExistence(timeout: 10))
		clickOutsideTheDialog(app)
		XCTAssertTrue(sheet.exists, "only a choice closes it")
	}

	@MainActor
	func testAClickBesideAnUntouchedDialogClosesIt() {
		let app = openBudget()
		app.typeKey("n", modifierFlags: .command)
		let sheet = element(app, "sheet.transaction")
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		clickOutsideTheDialog(app)
		XCTAssertTrue(sheet.waitForNonExistence(timeout: 5), "with nothing typed, the scrim closes it as Esc would")
	}

	// MARK: Keys

	@MainActor
	func testEscClosesAddTransactionAndNothingIsAdded() {
		let app = openBudget()
		app.typeKey("n", modifierFlags: .command)
		let sheet = element(app, "sheet.transaction")
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		sheet.textFields["transaction.payee"].typeText("Never Saved")
		app.typeKey(.escape, modifierFlags: [])
		XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
		app.typeKey("n", modifierFlags: .command)
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		XCTAssertEqual(sheet.textFields["transaction.payee"].value as? String, "", "a new dialog starts empty")
		app.typeKey(.escape, modifierFlags: [])
	}

	/// ⌘→ steps the Budget month. With a dialog open over the page it must not,
	/// or Move budget writes to a month the person never saw (VeritasCommands.step
	/// still guards only against a system sheet).
	@MainActor
	func testCommandArrowBehindMoveBudgetLeavesTheMonthAlone() {
		let app = openBudget()
		let label = app.staticTexts["budget.monthLabel"]
		XCTAssertTrue(label.waitForExistence(timeout: 5))
		let before = (label.value as? String) ?? label.label
		app.buttons["budget.moveBudget"].click()
		let sheet = element(app, "sheet.moveBudget")
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		sheet.popUpButtons["moveBudget.from"].click()
		app.menuItems.matching(NSPredicate(format: "title BEGINSWITH %@", "Groceries")).firstMatch.click()

		app.typeKey(.rightArrow, modifierFlags: .command)
		app.typeKey(.escape, modifierFlags: [])

		XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
		XCTAssertEqual((label.value as? String) ?? label.label, before, "the page behind the dialog stayed on its month")
	}

	/// With no dialog up, ⌘→ and ⌘← still step the month, including right after a dialog closes.
	@MainActor
	func testCommandArrowsStepTheMonthWithNoDialogAndAgainOnceOneCloses() {
		let app = openBudget()
		let label = app.staticTexts["budget.monthLabel"]
		XCTAssertTrue(label.waitForExistence(timeout: 5))
		let start = (label.value as? String) ?? label.label
		app.screen("budget").click()

		app.typeKey(.rightArrow, modifierFlags: .command)
		XCTAssertTrue(waitUntil { ((label.value as? String) ?? label.label) != start }, "⌘→ steps to the next month")
		let next = (label.value as? String) ?? label.label

		app.buttons["budget.moveBudget"].click()
		let sheet = element(app, "sheet.moveBudget")
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		app.typeKey(.escape, modifierFlags: [])
		XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
		app.screen("budget").click()

		app.typeKey(.leftArrow, modifierFlags: .command)
		XCTAssertTrue(waitUntil { ((label.value as? String) ?? label.label) == start }, "⌘← works again once the dialog is gone, from \(next)")
	}

	// MARK: Suggestions and the undo toast

	@MainActor
	func testApprovingASuggestionOffersUndoThatTakesBackOnlyThatApproval() {
		let app = openSuggestionsWithAReply()
		let before = undoTitle(app)
		app.buttons["suggestion.approve.c1"].click()
		XCTAssertTrue(app.buttons["suggestion.approve.c1"].waitForNonExistence(timeout: 5))

		let undo = app.buttons["toast.undo"]
		XCTAssertTrue(undo.waitForExistence(timeout: 5), "approving offers Undo")
		XCTAssertTrue(app.staticTexts["Changed the budgeted amount"].exists)
		XCTAssertEqual(undoTitle(app), "Undo Approve Suggestion")
		undo.click()

		XCTAssertTrue(undo.waitForNonExistence(timeout: 5), "the toast goes")
		XCTAssertEqual(undoTitle(app), before, "only the approval was taken back")
		app.menuBars.menuBarItems["Edit"].click()
		XCTAssertTrue(app.menuBars.menuItems["Redo Approve Suggestion"].isEnabled)
		app.typeKey(.escape, modifierFlags: [])
	}

	@MainActor
	func testCommandZAfterApprovingASuggestionUndoesOnceAndRetiresTheToast() {
		let app = openSuggestionsWithAReply()
		let before = undoTitle(app)
		app.buttons["suggestion.approve.c1"].click()
		XCTAssertTrue(app.buttons["toast.undo"].waitForExistence(timeout: 5))

		app.typeKey("z", modifierFlags: .command)

		XCTAssertTrue(app.buttons["toast.undo"].waitForNonExistence(timeout: 5), "the toast can't undo a second time")
		XCTAssertEqual(undoTitle(app), before)
	}

	// MARK: Turning off AI access

	@MainActor
	func testTurningOffAIAccessAsksInATakeoverThatEscLeavesOnAndReturnTurnsOff() {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		app.menuBars.menuBarItems["Magic Money"].click()
		app.menuItems["Connect an AI App"].click()
		let toggle = app.checkBoxes["settings.bridge"]
		XCTAssertTrue(toggle.waitForExistence(timeout: 5))
		toggle.click()
		let allow = app.buttons["bridge.consent.allow"]
		XCTAssertTrue(allow.waitForExistence(timeout: 5))
		allow.click()
		let setup = element(app, "settings.bridge.copyPrompt")
		XCTAssertTrue(setup.waitForExistence(timeout: 5))

		toggle.click()
		XCTAssertTrue(app.takeoverConfirm.waitForExistence(timeout: 5), "turning off asks in a takeover")
		app.typeKey(.escape, modifierFlags: [])
		XCTAssertTrue(app.takeoverConfirm.waitForNonExistence(timeout: 5))
		XCTAssertTrue(setup.exists, "Esc leaves access on")

		toggle.click()
		XCTAssertTrue(app.takeoverConfirm.waitForExistence(timeout: 5))
		app.typeKey(.return, modifierFlags: [])
		XCTAssertTrue(setup.waitForNonExistence(timeout: 5), "Return turns it off")
	}

	// MARK: Destructive confirms

	@MainActor
	func testDeletingARuleAsksFirstAndEscKeepsIt() {
		let app = openRules()
		let rule = element(app, "rule.amazon")
		openRuleMenu(app, item: "Delete…")
		XCTAssertTrue(app.takeoverConfirm.waitForExistence(timeout: 5), "the delete asks first")
		app.typeKey(.escape, modifierFlags: [])
		XCTAssertTrue(app.takeoverConfirm.waitForNonExistence(timeout: 5))
		XCTAssertTrue(rule.exists, "Esc keeps the rule")
	}

	@MainActor
	func testDeletingARuleWithReturnThenUndoingFromTheToastBringsItBack() {
		let app = openRules()
		let rule = element(app, "rule.amazon")
		openRuleMenu(app, item: "Delete…")
		XCTAssertTrue(app.takeoverConfirm.waitForExistence(timeout: 5))
		app.typeKey(.return, modifierFlags: [])
		XCTAssertTrue(rule.waitForNonExistence(timeout: 5), "Return confirms the delete")
		let undo = app.buttons["toast.undo"]
		XCTAssertTrue(undo.waitForExistence(timeout: 5), "the toast offers Undo")
		undo.click()
		XCTAssertTrue(rule.waitForExistence(timeout: 5), "Undo brings the rule back")
		XCTAssertTrue(undo.waitForNonExistence(timeout: 5), "and the toast goes")
	}

	@MainActor
	func testCommandZWhileTheToastShowsUndoesOnceAndRetiresTheToast() {
		let app = openRules()
		let rule = element(app, "rule.amazon")
		openRuleMenu(app, item: "Delete…")
		XCTAssertTrue(app.takeoverConfirm.waitForExistence(timeout: 5))
		app.takeoverConfirm.buttons["rule.amazon.confirmDelete"].click()
		XCTAssertTrue(rule.waitForNonExistence(timeout: 5))
		XCTAssertTrue(app.buttons["toast.undo"].waitForExistence(timeout: 5))
		app.typeKey("z", modifierFlags: .command)
		XCTAssertTrue(rule.waitForExistence(timeout: 5), "⌘Z takes back the same delete")
		XCTAssertTrue(app.buttons["toast.undo"].waitForNonExistence(timeout: 5), "the toast can't undo it a second time")
	}

	@MainActor
	func testDeleteBudgetAsksFirstAndEscKeepsTheBudgetOpen() {
		let app = openBudget()
		let file = app.menuBars.menuBarItems["File"]
		file.click()
		let deleteMenu = file.menuItems["Delete Budget"]
		XCTAssertTrue(deleteMenu.waitForExistence(timeout: 5))
		deleteMenu.hover()
		let item = deleteMenu.menuItems["Stub…"]
		XCTAssertTrue(item.waitForExistence(timeout: 5), "the open budget is first")
		item.click()
		XCTAssertTrue(app.takeoverConfirm.waitForExistence(timeout: 5), "Delete Budget always asks")
		XCTAssertTrue(app.buttons["deleteBudget.confirm"].exists)
		clickOutsideTheDialog(app)
		XCTAssertTrue(app.screen("budget").exists, "the budget is still open")
		if app.takeoverConfirm.exists {
			app.typeKey(.escape, modifierFlags: [])
		}
		XCTAssertTrue(app.takeoverConfirm.waitForNonExistence(timeout: 5))
		XCTAssertTrue(app.screen("budget").exists, "Esc keeps the budget")
		XCTAssertTrue(app.buttons["envelope.groceries.budgeted"].exists)
	}

	// MARK: The accent across a relaunch

	@MainActor
	func testTheAccentChoiceSurvivesARelaunch() {
		var app = openAppearance()
		addTeardownBlock { @MainActor in
			let reset = self.openAppearance()
			reset.buttons["settings.accent.amethyst"].click()
			reset.terminate()
		}
		let cobalt = app.buttons["settings.accent.cobalt"]
		XCTAssertTrue(cobalt.waitForExistence(timeout: 5))
		cobalt.click()
		XCTAssertTrue(cobalt.isSelected)
		XCTAssertEqual(app.text(of: app.staticTexts["settings.accent.name"]), "Cobalt")
		app.terminate()

		app = openAppearance()
		XCTAssertTrue(app.buttons["settings.accent.cobalt"].waitForExistence(timeout: 5))
		XCTAssertTrue(app.buttons["settings.accent.cobalt"].isSelected, "the next launch opens on Cobalt")
		XCTAssertFalse(app.buttons["settings.accent.amethyst"].isSelected)
	}

	// MARK: Helpers

	@MainActor
	private func openBudget() -> XCUIApplication {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		XCTAssertTrue(app.buttons["envelope.groceries.budgeted"].waitForExistence(timeout: 10))
		return app
	}

	@MainActor
	private func openRules() -> XCUIApplication {
		let app = openBudget()
		app.sidebar("automations").click()
		app.switchPage(to: "Rules")
		XCTAssertTrue(app.screen("rules").waitForExistence(timeout: 5))
		XCTAssertTrue(element(app, "rule.amazon").waitForExistence(timeout: 5))
		return app
	}

	@MainActor
	private func openRuleMenu(_ app: XCUIApplication, item: String) {
		let menu = app.menuButtons["rule.amazon.menu"]
		XCTAssertTrue(menu.waitForExistence(timeout: 5))
		menu.click()
		let items = app.menuItems.matching(NSPredicate(format: "title == %@", item))
		_ = items.firstMatch.waitForExistence(timeout: 5)
		items.allElementsBoundByIndex.first { $0.isHittable }?.click()
	}

	@MainActor
	private func openAppearance() -> XCUIApplication {
		let app = openBudget()
		app.screen("budget").click()
		app.typeKey(",", modifierFlags: .command)
		XCTAssertTrue(app.screen("settings").waitForExistence(timeout: 5))
		app.buttons["settings.group.appearance"].click()
		return app
	}

	@MainActor
	private func openSuggestionsWithAReply() -> XCUIApplication {
		NSPasteboard.general.clearContents()
		NSPasteboard.general.setString("proposal", forType: .string)
		let app = openBudget()
		app.menuBars.menuBarItems["Magic Money"].click()
		app.menuItems["Paste an AI Reply"].click()
		XCTAssertTrue(app.buttons["suggestion.approve.c1"].waitForExistence(timeout: 5))
		return app
	}

	/// The Edit menu's first item, which names the step ⌘Z would take back.
	@MainActor
	private func undoTitle(_ app: XCUIApplication) -> String {
		app.menuBars.menuBarItems["Edit"].click()
		let item = app.menuBars.menuItems.matching(NSPredicate(format: "title BEGINSWITH %@", "Undo")).firstMatch
		let title = item.waitForExistence(timeout: 5) ? item.title : ""
		app.typeKey(.escape, modifierFlags: [])
		return title
	}

	private func waitUntil(_ timeout: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
		let end = Date().addingTimeInterval(timeout)
		while !condition(), Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
		return condition()
	}

	/// A click on the blurred page, near the window's bottom-left corner, well clear of any dialog card.
	@MainActor
	private func clickOutsideTheDialog(_ app: XCUIApplication) {
		app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.95)).click()
	}

	@MainActor
	private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
		app.descendants(matching: .any)[id]
	}
}
