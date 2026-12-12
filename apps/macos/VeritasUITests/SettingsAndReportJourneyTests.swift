import XCTest

/// Open Budget, backups (R-REL-4), snapshot restore (R-REL-3), the Integrity
/// report (R-REL-2), and the Actual and Appearance settings.
final class SettingsAndReportJourneyTests: XCTestCase {
	override func setUp() {
		continueAfterFailure = false
	}

	@MainActor
	func testOpenBudgetListsBudgetsAndOpensOne() {
		let app = XCUIApplication.veritas(stub: "empty")
		XCTAssertTrue(app.buttons["newBudget"].waitForExistence(timeout: 10))
		app.typeKey("o", modifierFlags: .command)
		let row = app.descendants(matching: .any)["openBudget.household"]
		XCTAssertTrue(row.waitForExistence(timeout: 5))
		XCTAssertTrue(app.staticTexts["Untitled budget"].exists)
		attachScreenshot(of: app, named: "open-budget")
		app.buttons["openBudget.open"].click()
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
	}

	@MainActor
	func testChoosingABackupFolderAndBackingUpNow() {
		let app = openSettings(group: "backups")
		let lastBackup = app.staticTexts["settings.lastBackup"]
		XCTAssertTrue(lastBackup.waitForExistence(timeout: 5))
		XCTAssertEqual(lastBackup.value as? String, "Never")
		XCTAssertFalse(app.buttons["settings.backUpNow"].isEnabled)
		app.buttons["settings.chooseBackupFolder"].click()
		XCTAssertTrue(app.staticTexts["/stub/Backups"].waitForExistence(timeout: 5))
		app.buttons["settings.backUpNow"].click()
		XCTAssertTrue(waitUntil { (lastBackup.value as? String) != "Never" })
		attachScreenshot(of: app, named: "settings-backups")
	}

	@MainActor
	func testAFailedBackupRaisesTheBannerWithoutBlocking() {
		let app = openSettings(["-VeritasStubBackupProblem", "YES"], group: "backups")
		XCTAssertTrue(app.buttons["settings.chooseBackupFolder"].waitForExistence(timeout: 5))
		app.buttons["settings.chooseBackupFolder"].click()
		app.buttons["settings.backUpNow"].click()
		let banner = app.descendants(matching: .any)["backupBanner"]
		XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "value BEGINSWITH %@", "Can't write to")).firstMatch.waitForExistence(timeout: 5), "the popup says what went wrong")
		app.typeKey(.escape, modifierFlags: [])
		XCTAssertTrue(app.screen("settings").waitForDisappearance())
		XCTAssertTrue(banner.waitForExistence(timeout: 5), "the popup hides the page from accessibility, so the banner shows once it closes")
		attachScreenshot(of: app, named: "backup-failed")
		app.typeKey("3", modifierFlags: .command)
		XCTAssertTrue(app.screen("bills").waitForExistence(timeout: 5))
		XCTAssertTrue(banner.exists)
		banner.buttons["Show settings"].click()
		XCTAssertTrue(app.screen("settings").waitForExistence(timeout: 5))
	}

	@MainActor
	func testRestoringASnapshotAsksFirst() {
		let app = openSettings(group: "backups")
		let restore = app.buttons["settings.restore.hourly"]
		XCTAssertTrue(restore.waitForExistence(timeout: 5))
		restore.click()
		let confirm = app.buttons["Restore"]
		XCTAssertTrue(confirm.waitForExistence(timeout: 5))
		attachScreenshot(of: app, named: "restore-snapshot")
		confirm.click()
		XCTAssertTrue(app.buttons["settings.restore.restore"].waitForExistence(timeout: 5), "the restore's own snapshot is listed")
	}

	@MainActor
	func testTheIntegrityReportListsTheFindings() {
		let app = XCUIApplication.veritas(stub: "open", ["-VeritasStubReadOnly", "auditFailed", "-VeritasStubFindings", "YES"])
		let show = app.buttons["Show report"]
		XCTAssertTrue(show.waitForExistence(timeout: 10))
		show.click()
		let report = app.descendants(matching: .any)["sheet.integrityReport"]
		XCTAssertTrue(report.waitForExistence(timeout: 5))
		// Each finding reads as one element: its title, then where it is.
		let finding = report.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@ OR value BEGINSWITH %@", "Transfer with no other side", "Transfer with no other side")).firstMatch
		XCTAssertTrue(finding.waitForExistence(timeout: 5))
		attachScreenshot(of: app, named: "integrity-report")
		app.typeKey(.escape, modifierFlags: [])
		XCTAssertTrue(app.descendants(matching: .any)["sheet.integrityReport"].waitForDisappearance())
	}

	@MainActor
	func testTheActualAndAppearanceSections() {
		let app = openSettings(group: "actual")
		XCTAssertTrue(app.buttons["Import from Actual…"].waitForExistence(timeout: 5))
		XCTAssertTrue(app.buttons["Export to Actual…"].isEnabled)
		app.buttons["settings.group.appearance"].click()
		let appearance = app.descendants(matching: .any)["settings.appearance"]
		XCTAssertTrue(appearance.waitForExistence(timeout: 5))
		appearance.radioButtons["Dark"].click()
		attachScreenshot(of: app, named: "settings-appearance-dark")
		appearance.radioButtons["System"].click()
	}

	@MainActor
	func testTheSidebarListsEverySectionAndClickingOneOpensItOnTheRight() {
		let app = openSettings()
		for group in ["appearance", "budget", "layout", "nudges", "backups", "actual"] {
			XCTAssertTrue(app.buttons["settings.group.\(group)"].exists, group)
		}
		XCTAssertTrue(app.descendants(matching: .any)["settings.appearance"].exists, "Appearance is open first")
		attachScreenshot(of: app, named: "settings-appearance")
		app.buttons["settings.group.backups"].click()
		XCTAssertTrue(app.buttons["settings.chooseBackupFolder"].waitForExistence(timeout: 5))
		XCTAssertTrue(app.buttons["settings.group.backups"].exists, "the sidebar stays while a section is open")
	}

	/// Not yet run: it needs Ryan's keyboard session.
	@MainActor
	func testTheBudgetLayoutAndNudgeSectionsHoldTheirControls() {
		let app = openSettings(group: "budget")
		let celebrate = app.switches["settings.celebrate"]
		XCTAssertTrue(celebrate.waitForExistence(timeout: 5))
		XCTAssertEqual(celebrate.value as? Int, 1, "on by default")
		celebrate.click()
		XCTAssertEqual(celebrate.value as? Int, 0)
		celebrate.click()
		XCTAssertTrue(app.switches["settings.showHidden"].exists)
		attachScreenshot(of: app, named: "settings-budget")
		app.buttons["settings.group.layout"].click()
		let dense = app.switches["settings.dense"]
		XCTAssertTrue(dense.waitForExistence(timeout: 5))
		dense.click()
		XCTAssertEqual(dense.value as? Int, 1)
		dense.click()
		app.buttons["settings.group.nudges"].click()
		XCTAssertTrue(app.buttons["settings.showTour"].waitForExistence(timeout: 5))
		attachScreenshot(of: app, named: "settings-nudges")
	}

	/// Not yet run: it needs Ryan's keyboard session.
	@MainActor
	func testTheAccentSwatchesRecolorTheAppAndTheCloseButtonCloses() {
		let app = openSettings(group: "appearance")
		let cerulean = app.buttons["settings.accent.cerulean"]
		XCTAssertTrue(cerulean.waitForExistence(timeout: 5))
		cerulean.click()
		XCTAssertTrue(cerulean.isSelected)
		attachScreenshot(of: app, named: "settings-accent-cerulean")
		app.buttons["settings.accent.indigo"].click()
		app.buttons["settings.close"].click()
		XCTAssertTrue(app.screen("settings").waitForDisappearance())
	}

	@MainActor
	func testSearchOpensTheGroupAtTheControl() {
		let app = openSettings()
		let search = app.textFields["settings.search"]
		XCTAssertTrue(search.waitForExistence(timeout: 5))
		search.click()
		search.typeText("dark mode")
		let result = app.buttons["settings.result.appearance.mode"]
		XCTAssertTrue(result.waitForExistence(timeout: 5))
		attachScreenshot(of: app, named: "settings-search")
		result.click()
		XCTAssertTrue(app.descendants(matching: .any)["settings.appearance"].waitForExistence(timeout: 5))
		attachScreenshot(of: app, named: "settings-search-highlight")
	}

	@MainActor
	func testThePageBehindThePopupDoesNotTakeInput() {
		let app = openSettings()
		app.typeKey("3", modifierFlags: .command)
		XCTAssertFalse(app.screen("bills").waitForExistence(timeout: 1), "⌘3 does nothing behind the popup")
		XCTAssertTrue(app.screen("settings").exists)
		app.typeKey("n", modifierFlags: .command)
		XCTAssertFalse(app.descendants(matching: .any)["sheet.transaction"].waitForExistence(timeout: 1), "⌘N opens nothing behind it")
		app.typeKey("k", modifierFlags: .command)
		XCTAssertFalse(app.descendants(matching: .any)["palette"].waitForExistence(timeout: 1), "⌘K opens nothing behind it")
		XCTAssertFalse(app.buttons["budget.moveBudget"].isEnabled, "the toolbar is disabled too")
		app.typeKey(.escape, modifierFlags: [])
		XCTAssertTrue(app.screen("settings").waitForDisappearance())
		XCTAssertTrue(app.buttons["budget.moveBudget"].isEnabled)
	}

	@MainActor
	func testTheKeyboardWorksOnTheBudgetRightAfterClosingTheSettings() {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		app.descendants(matching: .any)["envelope.groceries"].click()
		app.typeKey(",", modifierFlags: .command)
		XCTAssertTrue(app.screen("settings").waitForExistence(timeout: 5))
		app.typeKey(.escape, modifierFlags: [])
		XCTAssertTrue(app.screen("settings").waitForDisappearance())
		app.typeKey(.downArrow, modifierFlags: [])
		app.typeKey(.return, modifierFlags: [])
		let field = app.textFields["amountField"]
		XCTAssertTrue(field.waitForExistence(timeout: 5), "↓ and Return reach the Budget without a click")
		XCTAssertNotEqual(field.value as? String, "412.00", "↓ moved the selection off Groceries")
	}

	/// CLS-12.23: Settings, Currency changes how amounts are shown and nothing stored.
	@MainActor
	func testChoosingACurrencyChangesHowAmountsAreShownAsOneNamedStep() {
		let app = openSettings(group: "budget")
		let picker = app.popUpButtons["settings.currency"]
		XCTAssertTrue(picker.waitForExistence(timeout: 5))
		let groceries = app.buttons["envelope.groceries.budgeted"]
		picker.click()
		let euro = app.menuItems["EUR - Euro (€)"]
		XCTAssertTrue(euro.waitForExistence(timeout: 5))
		euro.click()
		XCTAssertTrue(waitUntil { picker.value as? String == "EUR - Euro (€)" }, String(describing: picker.value))
		attachScreenshot(of: app, named: "settings-currency")
		app.typeKey(.escape, modifierFlags: [])
		XCTAssertTrue(app.screen("settings").waitForDisappearance())
		let shown = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "412,00", "412,00")
		XCTAssertTrue(waitUntil { shown.evaluate(with: groceries) }, groceries.label)
		app.menuBars.menuBarItems["Edit"].click()
		XCTAssertTrue(app.menuBars.menuItems["Undo Change Currency"].isEnabled, "one named undo step")
		app.typeKey(.escape, modifierFlags: [])
	}

	@MainActor
	func testAReadOnlyBudgetCannotChangeItsCurrency() {
		let app = openSettings(["-VeritasStubReadOnly", "newerActualVersion"], group: "budget")
		let picker = app.popUpButtons["settings.currency"]
		XCTAssertTrue(picker.waitForExistence(timeout: 5))
		XCTAssertFalse(picker.isEnabled)
	}

	@MainActor
	func testEscAndAClickOutsideCloseTheSettings() {
		let app = openSettings()
		app.typeKey(.escape, modifierFlags: [])
		XCTAssertTrue(app.screen("settings").waitForDisappearance())
		app.sidebar("settings").click()
		XCTAssertTrue(app.screen("settings").waitForExistence(timeout: 5))
		app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.97)).click()
		XCTAssertTrue(app.screen("settings").waitForDisappearance())
	}

	@MainActor
	private func openSettings(_ extra: [String] = [], group: String? = nil) -> XCUIApplication {
		let app = XCUIApplication.veritas(stub: "open", extra)
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		app.screen("budget").click()
		app.typeKey(",", modifierFlags: .command)
		XCTAssertTrue(app.screen("settings").waitForExistence(timeout: 5))
		if let group {
			app.buttons["settings.group.\(group)"].click()
		}
		return app
	}

	private func waitUntil(_ condition: @escaping () -> Bool) -> Bool {
		let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
		return XCTWaiter().wait(for: [expectation], timeout: 5) == .completed
	}
}
