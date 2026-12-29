import XCTest

/// Open Budget, backups (R-REL-4), snapshot restore (R-REL-3), the Integrity
/// report (R-REL-2), and the Actual and Appearance settings.
final class SettingsAndReportJourneyTests: XCTestCase {
	override func setUp() {
		continueAfterFailure = false
	}

	@MainActor
	func testOpenBudgetOpensAFileWithOpenOther() {
		let app = XCUIApplication.veritas(stub: "empty", ["-VeritasOpenOther", "Household.veritas"])
		XCTAssertTrue(app.buttons["newBudget"].waitForExistence(timeout: 10))
		app.typeKey("o", modifierFlags: .command)
		let sheet = app.descendants(matching: .any)["sheet.openBudget"]
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		XCTAssertTrue(sheet.staticTexts["Budgets you open show up here, and Open Other… finds any other budget file."].exists)
		XCTAssertFalse(sheet.buttons["openBudget.open"].isEnabled)
		attachScreenshot(of: app, named: "open-budget")
		sheet.buttons["openBudget.openOther"].click()
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))

		app.typeKey("o", modifierFlags: .command)
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		let row = sheet.descendants(matching: .any)["openBudget.Household"]
		XCTAssertTrue(row.waitForExistence(timeout: 5), "the file is in the recent list now, under the stub budget's name")
		attachScreenshot(of: app, named: "open-budget-recent")
	}

	@MainActor
	func testChoosingABackupFolderAndBackingUpNow() {
		let app = openSettings(["-VeritasStubNoBackupFolder", "YES"], group: "backups")
		let lastBackup = app.staticTexts["settings.lastBackup"]
		XCTAssertTrue(lastBackup.waitForExistence(timeout: 5))
		XCTAssertEqual(lastBackup.value as? String, "Never")
		XCTAssertFalse(app.buttons["settings.backUpNow"].isEnabled)
		app.buttons["settings.chooseBackupFolder"].click()
		XCTAssertTrue(app.staticTexts["/Users/Shared/Budgets/Backups"].waitForExistence(timeout: 5))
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
		app.sidebar("bills").click()
		XCTAssertTrue(app.screen("bills").waitForExistence(timeout: 5))
		XCTAssertTrue(banner.exists)
		banner.buttons["Show Settings"].click()
		XCTAssertTrue(app.screen("settings").waitForExistence(timeout: 5))
		XCTAssertTrue(app.buttons["settings.chooseBackupFolder"].waitForExistence(timeout: 5), "Show Settings opens Backups, not the first pane")
	}

	@MainActor
	func testTheScheduleIsDailyUntilItIsChangedToWeeklyOrOff() {
		let app = openSettings(group: "backups")
		let schedule = app.popUpButtons["settings.backupSchedule"]
		XCTAssertTrue(schedule.waitForExistence(timeout: 5))
		XCTAssertEqual(schedule.value as? String, "Daily")
		schedule.click()
		XCTAssertTrue(app.menuItems["Weekly"].exists)
		XCTAssertTrue(app.menuItems["Off"].exists)
		app.menuItems["Weekly"].click()
		XCTAssertTrue(waitUntil { (schedule.value as? String) == "Weekly" })
		schedule.click()
		app.menuItems["Off"].click()
		XCTAssertTrue(waitUntil { (schedule.value as? String) == "Off" })
	}

	@MainActor
	func testABudgetUsesTheDefaultFolderUntilItGetsItsOwn() {
		let app = openSettings(group: "backups")
		let folder = app.staticTexts["settings.backupFolder"]
		XCTAssertTrue(folder.waitForExistence(timeout: 5))
		XCTAssertEqual(app.text(of: folder), "/Users/Shared/Budgets/Backups")
		XCTAssertEqual(app.text(of: app.staticTexts["settings.defaultBackupFolder"]), "/Users/Shared/Budgets/Backups")
		XCTAssertFalse(app.buttons["settings.useDefaultBackupFolder"].exists, "it already uses the default")
		app.buttons["settings.chooseBackupFolder"].click()
		let useDefault = app.buttons["settings.useDefaultBackupFolder"]
		XCTAssertTrue(useDefault.waitForExistence(timeout: 5), "now it has a folder of its own")
		useDefault.click()
		XCTAssertTrue(useDefault.waitForDisappearance())
	}

	@MainActor
	func testChoosingTheDefaultFolderSetsItForABudgetWithoutOne() {
		let app = openSettings(["-VeritasStubNoBackupFolder", "YES"], group: "backups")
		let folder = app.staticTexts["settings.backupFolder"]
		XCTAssertTrue(folder.waitForExistence(timeout: 5))
		XCTAssertEqual(app.text(of: folder), "None")
		app.buttons["settings.chooseDefaultBackupFolder"].click()
		XCTAssertTrue(waitUntil { app.text(of: folder) == "/Users/Shared/Budgets/Backups" })
		XCTAssertTrue(app.buttons["settings.backUpNow"].isEnabled)
	}

	@MainActor
	func testStorageListsTheWorkingCopiesAndRemovesOne() {
		let app = openBudgetsOnThisMac()
		let cabin = app.descendants(matching: .any)["settings.storage.row.stub-cabin"]
		XCTAssertTrue(cabin.waitForExistence(timeout: 5))
		XCTAssertEqual(app.text(of: app.staticTexts["settings.storage.path.stub-cabin"]), "/Users/Shared/Budgets/Cabin.veritas")
		XCTAssertTrue(app.staticTexts["settings.storage.detail.stub-cabin"].exists, "last saved and size")
		XCTAssertTrue(app.buttons["settings.storage.show.stub-cabin"].exists, "the file is there, so Finder can show it")
		attachScreenshot(of: app, named: "settings-storage")

		app.buttons["settings.storage.remove.stub-cabin"].click()
		let confirm = app.buttons["Remove"]
		XCTAssertTrue(confirm.waitForExistence(timeout: 5), "the file is still there, so it asks first")
		XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", "stays where it is", "stays where it is")).firstMatch.exists)
		attachScreenshot(of: app, named: "settings-storage-remove")
		app.buttons["Cancel"].click()
		XCTAssertTrue(cabin.exists, "cancelling keeps the copy")

		app.buttons["settings.storage.remove.stub-cabin"].click()
		confirm.click()
		XCTAssertTrue(cabin.waitForDisappearance())
		XCTAssertTrue(app.descendants(matching: .any)["settings.storage.row.stub-archive"].exists, "the other copy is untouched")
	}

	@MainActor
	func testACopyWhoseFileIsGoneIsRemovedWithoutAsking() {
		let app = openBudgetsOnThisMac()
		let archive = app.descendants(matching: .any)["settings.storage.row.stub-archive"]
		XCTAssertTrue(archive.waitForExistence(timeout: 5))
		XCTAssertEqual(app.text(of: app.staticTexts["settings.storage.path.stub-archive"]), "Can't be found")
		XCTAssertFalse(app.buttons["settings.storage.show.stub-archive"].exists, "nothing to show")
		app.buttons["settings.storage.remove.stub-archive"].click()
		XCTAssertTrue(archive.waitForDisappearance())
		XCTAssertFalse(app.buttons["Remove"].exists)
	}

	@MainActor
	func testACopyHoldingUnsavedChangesCannotBeRemovedWhileItsFileIsThere() {
		let app = openBudgetsOnThisMac()
		let lake = app.descendants(matching: .any)["settings.storage.row.stub-lake"]
		XCTAssertTrue(lake.waitForExistence(timeout: 5))
		XCTAssertTrue(app.staticTexts["settings.storage.block.stub-lake"].exists, "it says why")
		XCTAssertFalse(app.buttons["settings.storage.remove.stub-lake"].isEnabled)
		attachScreenshot(of: app, named: "settings-storage-blocked")
	}

	@MainActor
	func testACopyHoldingUnsavedChangesWhoseFileIsGoneAsksAndSaysTheyAreDeleted() {
		let app = openBudgetsOnThisMac()
		let boat = app.descendants(matching: .any)["settings.storage.row.stub-boat"]
		XCTAssertTrue(boat.waitForExistence(timeout: 5))
		app.buttons["settings.storage.remove.stub-boat"].click()
		let confirm = app.buttons["Remove"]
		XCTAssertTrue(confirm.waitForExistence(timeout: 5), "unsaved changes are worth a question")
		XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", "deletes those changes for good", "deletes those changes for good")).firstMatch.exists)
		attachScreenshot(of: app, named: "settings-storage-remove-unsaved")
		app.buttons["Cancel"].click()
		XCTAssertTrue(boat.exists)
		app.buttons["settings.storage.remove.stub-boat"].click()
		confirm.click()
		XCTAssertTrue(boat.waitForDisappearance())
	}

	@MainActor
	func testACopyAWindowHasOpenCannotBeRemoved() {
		let app = openBudgetsOnThisMac()
		XCTAssertTrue(app.descendants(matching: .any)["settings.storage.row.stub-garden"].waitForExistence(timeout: 5))
		XCTAssertTrue(app.staticTexts["settings.storage.block.stub-garden"].exists)
		XCTAssertFalse(app.buttons["settings.storage.remove.stub-garden"].isEnabled)
	}

	@MainActor
	func testAMacWithoutABackupFolderKeepsAskingUntilOneIsChosen() {
		let app = XCUIApplication.veritas(stub: "open", ["-VeritasStubNoBackupFolder", "YES"])
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		let banner = app.descendants(matching: .any)["backupFolderBanner"]
		XCTAssertTrue(banner.waitForExistence(timeout: 5))
		attachScreenshot(of: app, named: "backup-folder-banner")
		app.buttons["backupFolderBannerAction"].click()
		XCTAssertTrue(banner.waitForDisappearance(), "a folder is set, so the banner goes")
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
		let show = app.buttons["Show Report"]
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
	func testTheImportExportAndAppearanceSections() {
		let app = openSettings(group: "importExport")
		XCTAssertTrue(app.buttons["settings.import.actual"].waitForExistence(timeout: 5))
		XCTAssertTrue(app.buttons["settings.export.actual"].isEnabled)
		app.buttons["settings.group.appearance"].click()
		let appearance = app.descendants(matching: .any)["settings.appearance"]
		XCTAssertTrue(appearance.waitForExistence(timeout: 5))
		appearance.radioButtons["Dark"].click()
		attachScreenshot(of: app, named: "settings-appearance-dark")
		appearance.radioButtons["Like the system"].click()
	}

	@MainActor
	func testTheSidebarListsEverySectionAndClickingOneOpensItOnTheRight() {
		let app = openSettings()
		for group in ["appearance", "sidebar", "budget", "dates", "nudges", "backups", "importExport"] {
			XCTAssertTrue(app.buttons["settings.group.\(group)"].exists, group)
		}
		XCTAssertTrue(app.descendants(matching: .any)["settings.appearance"].exists, "Appearance is open first")
		attachScreenshot(of: app, named: "settings-appearance")
		app.buttons["settings.group.backups"].click()
		XCTAssertTrue(app.buttons["settings.chooseBackupFolder"].waitForExistence(timeout: 5))
		XCTAssertTrue(app.buttons["settings.group.backups"].exists, "the sidebar stays while a section is open")
	}

	/// Settings' switch-style toggles reach XCUITest as checkboxes.
	@MainActor
	func testTheBudgetScreenAndNudgeSectionsHoldTheirControls() {
		let app = openSettings(group: "budget")
		XCTAssertTrue(app.checkBoxes["settings.showHidden"].waitForExistence(timeout: 5))
		let dense = app.checkBoxes["settings.dense"]
		XCTAssertTrue(dense.exists)
		dense.click()
		XCTAssertEqual(dense.value as? Int, 1)
		dense.click()
		attachScreenshot(of: app, named: "settings-budget")
		app.buttons["settings.group.nudges"].click()
		let celebrate = app.checkBoxes["settings.celebrate"]
		XCTAssertTrue(celebrate.waitForExistence(timeout: 5))
		XCTAssertEqual(celebrate.value as? Int, 1, "on by default")
		celebrate.click()
		XCTAssertEqual(celebrate.value as? Int, 0)
		celebrate.click()
		XCTAssertTrue(app.buttons["settings.showTour"].exists)
		attachScreenshot(of: app, named: "settings-nudges")
	}

	@MainActor
	func testTheAccentSwatchesRecolorTheAppAndTheCloseButtonCloses() {
		let app = openSettings(group: "appearance")
		let cobalt = app.buttons["settings.accent.cobalt"]
		XCTAssertTrue(cobalt.waitForExistence(timeout: 5))
		cobalt.click()
		XCTAssertTrue(cobalt.isSelected)
		attachScreenshot(of: app, named: "settings-accent-cobalt")
		app.buttons["settings.accent.amethyst"].click()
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
		app.typeKey("4", modifierFlags: .command)
		XCTAssertFalse(app.screen("bills").waitForExistence(timeout: 1), "⌘4 does nothing behind the popup")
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
		let app = openSettings(group: "dates")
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
		let app = openSettings(["-VeritasStubReadOnly", "newerActualVersion"], group: "dates")
		let picker = app.popUpButtons["settings.currency"]
		XCTAssertTrue(picker.waitForExistence(timeout: 5))
		XCTAssertFalse(picker.isEnabled)
	}

	/// CLS-12.24: the number format changes how amounts read on screen, as one named step.
	@MainActor
	func testChangingTheNumberFormatRewritesEveryAmountAsOneNamedStep() {
		let app = openSettings(group: "dates")
		let picker = app.popUpButtons["settings.numberFormat"]
		XCTAssertTrue(picker.waitForExistence(timeout: 5))
		XCTAssertEqual(picker.value as? String, "1,000.33")
		let groceries = app.buttons["envelope.groceries.budgeted"]
		picker.click()
		let dotComma = app.menuItems["1.000,33"]
		XCTAssertTrue(dotComma.waitForExistence(timeout: 5))
		dotComma.click()
		XCTAssertTrue(waitUntil { picker.value as? String == "1.000,33" }, String(describing: picker.value))
		attachScreenshot(of: app, named: "settings-number-format")
		app.typeKey(.escape, modifierFlags: [])
		XCTAssertTrue(app.screen("settings").waitForDisappearance())
		let shown = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "412,00", "412,00")
		XCTAssertTrue(waitUntil { shown.evaluate(with: groceries) }, groceries.label)
		app.menuBars.menuBarItems["Edit"].click()
		XCTAssertTrue(app.menuBars.menuItems["Undo Change Number Format"].isEnabled, "one named undo step")
		app.typeKey(.escape, modifierFlags: [])
	}

	/// CLS-12.24: hiding decimal places drops them from the amounts and from the format picker's examples.
	@MainActor
	func testHidingDecimalPlacesDropsTheCentsEverywhere() {
		let app = openSettings(group: "dates")
		let toggle = app.checkBoxes["settings.hideDecimals"]
		XCTAssertTrue(toggle.waitForExistence(timeout: 5))
		XCTAssertEqual(toggle.value as? Int, 0)
		toggle.click()
		XCTAssertTrue(waitUntil { toggle.value as? Int == 1 })
		XCTAssertEqual(app.popUpButtons["settings.numberFormat"].value as? String, "1,000", "the examples drop the fraction")
		app.typeKey(.escape, modifierFlags: [])
		XCTAssertTrue(app.screen("settings").waitForDisappearance())
		let groceries = app.buttons["envelope.groceries.budgeted"]
		XCTAssertTrue(waitUntil { !groceries.label.contains("412.00") && groceries.label.contains("412") }, groceries.label)
		app.menuBars.menuBarItems["Edit"].click()
		XCTAssertTrue(app.menuBars.menuItems["Undo Change Decimal Places"].isEnabled)
		app.typeKey(.escape, modifierFlags: [])
	}

	/// CLS-12.24: the symbol's controls word their examples with the budget's symbol and exist only while it has a currency.
	@MainActor
	func testTheSymbolControlsFollowTheBudgetsCurrency() {
		let app = openSettings(group: "dates")
		let position = app.popUpButtons["settings.symbolPosition"]
		let space = app.checkBoxes["settings.symbolSpace"]
		XCTAssertTrue(position.waitForExistence(timeout: 5))
		XCTAssertEqual(position.value as? String, "Before amount (e.g. $100)")
		position.click()
		let after = app.menuItems["After amount (e.g. 100$)"]
		XCTAssertTrue(after.waitForExistence(timeout: 5))
		after.click()
		XCTAssertTrue(waitUntil { position.value as? String == "After amount (e.g. 100$)" }, String(describing: position.value))
		space.click()
		XCTAssertTrue(waitUntil { position.value as? String == "After amount (e.g. 100 $)" }, String(describing: position.value))
		attachScreenshot(of: app, named: "settings-symbol")

		let currency = app.popUpButtons["settings.currency"]
		currency.click()
		app.menuItems["None"].click()
		XCTAssertTrue(waitUntil { !position.exists && !space.exists }, "no currency, no symbol to place")
		XCTAssertTrue(app.popUpButtons["settings.numberFormat"].exists)
		XCTAssertTrue(app.checkBoxes["settings.hideDecimals"].exists)
	}

	@MainActor
	func testAReadOnlyBudgetCannotChangeItsNumberFormat() {
		let app = openSettings(["-VeritasStubReadOnly", "newerActualVersion"], group: "dates")
		XCTAssertTrue(app.popUpButtons["settings.numberFormat"].waitForExistence(timeout: 5))
		XCTAssertFalse(app.popUpButtons["settings.numberFormat"].isEnabled)
		XCTAssertFalse(app.checkBoxes["settings.hideDecimals"].isEnabled)
		XCTAssertFalse(app.popUpButtons["settings.symbolPosition"].isEnabled)
		XCTAssertFalse(app.checkBoxes["settings.symbolSpace"].isEnabled)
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

	/// Its search result opens Backups scrolled to Budgets on this Mac, which
	/// sits below the fold at the minimum window size.
	@MainActor
	private func openBudgetsOnThisMac() -> XCUIApplication {
		let app = openSettings()
		let search = app.textFields["settings.search"]
		XCTAssertTrue(search.waitForExistence(timeout: 5))
		search.click()
		search.typeText("budgets on this mac")
		let result = app.buttons["settings.result.backups.budgets"]
		XCTAssertTrue(result.waitForExistence(timeout: 5))
		result.click()
		XCTAssertTrue(app.buttons["settings.chooseBackupFolder"].waitForExistence(timeout: 5), "the result opens Backups")
		return app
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
