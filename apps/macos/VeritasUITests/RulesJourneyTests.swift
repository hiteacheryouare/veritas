import XCTest

/// The Rules page against the stub (R-RULE-2, R-RULE-3): the sentence list,
/// the editor, Apply to existing, and the rules Veritas only shows.
final class RulesJourneyTests: XCTestCase {
	override func setUp() {
		continueAfterFailure = false
	}

	@MainActor
	func testRulesOpenFromTheSidebarUnderBills() {
		let app = openRules()
		XCTAssertTrue(app.staticTexts["Before"].exists)
		XCTAssertTrue(app.staticTexts["Default"].exists)
		XCTAssertTrue(app.staticTexts["After"].exists)
		let amazon = app.descendants(matching: .any)["rule.amazon"]
		XCTAssertTrue(amazon.staticTexts["When imported payee contains \u{201C}GREENLEAF\u{201D}"].exists)
		XCTAssertTrue(amazon.staticTexts["set payee to Greenleaf Market"].exists)
		attachScreenshot(of: app, named: "rules")
	}

	@MainActor
	func testCreatingARule() {
		let app = openRules()
		app.buttons["rules.new"].click()
		let sheet = app.descendants(matching: .any)["sheet.ruleEditor"]
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		let text = sheet.textFields["ruleEditor.condition.0.value"]
		text.click()
		text.typeText("NETFLIX")
		sheet.popUpButtons["ruleEditor.action.0.value"].click()
		menuItem(app, "Hobbies")?.click()
		attachScreenshot(of: app, named: "new-rule")
		sheet.buttons["ruleEditor.save"].click()
		XCTAssertTrue(sheet.waitForDisappearance())
		let created = app.descendants(matching: .any)["rule.new-rule-1"]
		XCTAssertTrue(created.waitForExistence(timeout: 5))
		XCTAssertTrue(created.staticTexts["When imported payee contains \u{201C}NETFLIX\u{201D}"].exists)
		XCTAssertTrue(created.staticTexts["set envelope to Hobbies"].exists)
	}

	@MainActor
	func testAnEmptyConditionIsRefusedBesideTheSentence() {
		let app = openRules()
		app.buttons["rules.new"].click()
		let sheet = app.descendants(matching: .any)["sheet.ruleEditor"]
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		sheet.popUpButtons["ruleEditor.action.0.value"].click()
		menuItem(app, "Hobbies")?.click()
		sheet.buttons["ruleEditor.save"].click()
		XCTAssertTrue(sheet.descendants(matching: .any)["ruleEditor.problem"].waitForExistence(timeout: 5))
		XCTAssertTrue(sheet.exists, "the editor stays open")
	}

	@MainActor
	func testTheStagePickerSitsBehindMoreOptions() {
		let app = openRules()
		app.buttons["rules.new"].click()
		let sheet = app.descendants(matching: .any)["sheet.ruleEditor"]
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		XCTAssertFalse(sheet.radioGroups["ruleEditor.stage"].exists, "the stage starts tucked away")
		sheet.buttons["ruleEditor.more"].click()
		XCTAssertTrue(sheet.radioGroups["ruleEditor.stage"].waitForExistence(timeout: 5))
	}

	@MainActor
	func testEditingARule() {
		let app = openRules()
		openMenu(app, rule: "amazon", item: "Edit…")
		let sheet = app.descendants(matching: .any)["sheet.ruleEditor"]
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		let text = sheet.textFields["ruleEditor.condition.0.value"]
		XCTAssertEqual(text.value as? String, "GREENLEAF")
		text.click()
		text.typeKey("a", modifierFlags: .command)
		text.typeText("GREENLEAF MARKET")
		sheet.buttons["ruleEditor.addAction"].click()
		XCTAssertTrue(sheet.popUpButtons["ruleEditor.action.2.kind"].waitForExistence(timeout: 5))
		attachScreenshot(of: app, named: "edit-rule")
		sheet.buttons["ruleEditor.action.2.remove"].click()
		sheet.buttons["ruleEditor.save"].click()
		XCTAssertTrue(sheet.waitForDisappearance())
		let amazon = app.descendants(matching: .any)["rule.amazon"]
		XCTAssertTrue(amazon.staticTexts["When imported payee contains \u{201C}GREENLEAF MARKET\u{201D}"].waitForExistence(timeout: 5))
	}

	@MainActor
	func testApplyToExistingLeavesTheLockedRowUnticked() {
		let app = openRules()
		openMenu(app, rule: "amazon", item: "Apply to Existing…")
		let sheet = app.descendants(matching: .any)["sheet.applyRule"]
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		let locked = sheet.checkBoxes["applyRule.row.tx-reconciled.tick"]
		XCTAssertEqual(locked.value as? Int, 0, "a reconciled row starts unticked")
		XCTAssertEqual(sheet.checkBoxes["applyRule.row.tx-1.tick"].value as? Int, 1)
		XCTAssertTrue(sheet.descendants(matching: .any)["applyRule.row.tx-reconciled.locked"].exists)
		XCTAssertTrue(sheet.staticTexts["applyRule.row.tx-reconciled.reconciledWarning"].exists)
		XCTAssertTrue(sheet.staticTexts["Uncategorized"].exists, "a row with no envelope reads Uncategorized, not nothing")
		let apply = sheet.buttons["applyRule.apply"]
		XCTAssertEqual(apply.label, "Apply to 2")
		attachScreenshot(of: app, named: "apply-to-existing")
		locked.click()
		XCTAssertEqual(locked.value as? Int, 1, "it stays pickable")
		XCTAssertEqual(apply.label, "Apply to 3")
		apply.click()
		XCTAssertTrue(sheet.waitForDisappearance())
	}

	@MainActor
	func testApplyToExistingFromTheEditorPreviewsTheDraft() {
		let app = openRules()
		openMenu(app, rule: "amazon", item: "Edit…")
		let editor = app.descendants(matching: .any)["sheet.ruleEditor"]
		XCTAssertTrue(editor.waitForExistence(timeout: 5))
		editor.buttons["ruleEditor.applyToExisting"].click()
		let preview = app.descendants(matching: .any)["sheet.applyRule"]
		XCTAssertTrue(preview.waitForExistence(timeout: 5))
		preview.buttons["applyRule.cancel"].click()
		XCTAssertTrue(preview.waitForDisappearance())
		XCTAssertTrue(editor.exists, "the editor is still open with its draft")
	}

	@MainActor
	func testTheEditInActualRowIsReadOnly() {
		let app = openRules()
		let row = app.descendants(matching: .any)["rule.monthly-gym"]
		XCTAssertTrue(row.waitForExistence(timeout: 5))
		XCTAssertFalse(app.menuButtons["rule.monthly-gym.menu"].exists)
		XCTAssertTrue(app.buttons["rule.monthly-gym.editInActual"].exists)
		row.doubleClick()
		let reasons = app.staticTexts["rule.monthly-gym.reasons"]
		XCTAssertTrue(reasons.waitForExistence(timeout: 5), "a double-click says why instead of opening the editor")
		XCTAssertFalse(app.descendants(matching: .any)["sheet.ruleEditor"].exists)
	}

	@MainActor
	func testEditInActualSaysWhy() {
		let app = openRules()
		app.buttons["rule.monthly-gym.editInActual"].click()
		let reasons = app.staticTexts["rule.monthly-gym.reasons"]
		XCTAssertTrue(reasons.waitForExistence(timeout: 5))
		XCTAssertTrue((reasons.value as? String ?? reasons.label).contains("a value the sentence editor can't show"))
		attachScreenshot(of: app, named: "edit-in-actual")
	}

	@MainActor
	func testATemplateIsEditedAsText() {
		let app = openRules()
		let row = app.descendants(matching: .any)["rule.templated"]
		XCTAssertTrue(row.waitForExistence(timeout: 5))
		XCTAssertTrue(row.staticTexts["rule.templated.actualOnly"].exists, "Veritas doesn't run a template")
		openMenu(app, rule: "templated", item: "Edit…")
		let editor = app.descendants(matching: .any)["sheet.ruleEditor"]
		XCTAssertTrue(editor.waitForExistence(timeout: 5))
		let template = editor.textFields["ruleEditor.action.0.value"]
		XCTAssertTrue(template.waitForExistence(timeout: 5), "the template's field")
		XCTAssertEqual(template.value as? String, "{{imported_payee}} via card")
		let note = NSPredicate(format: "value == %@ OR label == %@", "We don't run rules with templates or formulas. Actual does, on transactions you add or import there.", "We don't run rules with templates or formulas. Actual does, on transactions you add or import there.")
		XCTAssertTrue(editor.staticTexts.matching(note).firstMatch.exists, "the note says Actual runs it")
		template.click()
		template.typeKey("a", modifierFlags: .command)
		template.typeText("{{imported_payee}} by card")
		attachScreenshot(of: app, named: "template-edit")
		editor.buttons["ruleEditor.save"].click()
		XCTAssertTrue(editor.waitForDisappearance())
		let saved = NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", "{{imported_payee}} by card", "{{imported_payee}} by card")
		XCTAssertTrue(row.staticTexts.matching(saved).firstMatch.waitForExistence(timeout: 5), "the row shows the edited template")
	}

	@MainActor
	func testABillsRuleOpensItsBill() {
		let app = openRules()
		XCTAssertFalse(app.menuButtons["rule.rent-rule.menu"].exists)
		app.buttons["rule.rent-rule.openBill"].click()
		let editor = app.descendants(matching: .any)["sheet.billEditor"]
		XCTAssertTrue(editor.waitForExistence(timeout: 5), "the rule's bill opens in its editor")
		app.typeKey(.escape, modifierFlags: [])
		XCTAssertTrue(editor.waitForDisappearance())
		XCTAssertTrue(app.screen("bills").waitForExistence(timeout: 5), "on Bills")
	}

	@MainActor
	private func openRules() -> XCUIApplication {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.buttons["envelope.groceries.budgeted"].waitForExistence(timeout: 10))
		app.sidebar("automations").click()
		app.switchPage(to: "Rules")
		XCTAssertTrue(app.screen("rules").waitForExistence(timeout: 5))
		XCTAssertTrue(app.descendants(matching: .any)["rule.amazon"].waitForExistence(timeout: 5))
		return app
	}

	@MainActor
	private func openMenu(_ app: XCUIApplication, rule: String, item: String) {
		let menu = app.menuButtons["rule.\(rule).menu"]
		XCTAssertTrue(menu.waitForExistence(timeout: 5))
		menu.click()
		menuItem(app, item)?.click()
	}

	/// An open menu's item is the hittable one; the menu bar can hold the same title.
	@MainActor
	private func menuItem(_ app: XCUIApplication, _ title: String) -> XCUIElement? {
		let items = app.menuItems.matching(NSPredicate(format: "title == %@", title))
		_ = items.firstMatch.waitForExistence(timeout: 5)
		return items.allElementsBoundByIndex.first { $0.isHittable }
	}
}
