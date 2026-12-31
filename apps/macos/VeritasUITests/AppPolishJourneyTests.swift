import XCTest

/// The first screen, the four Settings areas, Import & Export, and the
/// explainers the experience setting turns on.
final class AppPolishJourneyTests: XCTestCase {
	override func setUp() {
		continueAfterFailure = false
	}

	@MainActor
	func testWithNoBudgetOpenTheFirstScreenOffersAFreshBudgetAndEveryImporter() {
		let app = XCUIApplication.veritas(stub: "empty")
		XCTAssertTrue(app.screen("importFrom").waitForExistence(timeout: 10))
		XCTAssertTrue(app.descendants(matching: .any)["importFrom.title"].exists)
		for tile in ["newBudget", "importFromActual", "importFromYnab", "importBankFile", "importAppCsv", "openVeritasBudget"] {
			XCTAssertTrue(app.buttons[tile].exists, tile)
		}
		attachScreenshot(of: app, named: "import-from")
		app.buttons["importFromActual"].click()
		XCTAssertTrue(app.screen("importFrom").exists, "a tile only chooses; Continue goes on")
		app.startBudget(from: "newBudget")
		XCTAssertTrue(app.buttons["onboarding.experience.experienced"].waitForExistence(timeout: 10), "a fresh budget opens on the experience question")
		XCTAssertFalse(app.buttons["onboarding.source.fresh"].exists, "the source question was already answered")
	}

	@MainActor
	func testImportAndExportListsEveryImporterAndExporter() {
		let app = openSettings(group: "importExport")
		for id in ["settings.import.actual", "settings.import.ynab", "settings.import.bankFile", "settings.import.appCsv", "settings.import.mappings"] {
			XCTAssertTrue(app.buttons[id].waitForExistence(timeout: 5), id)
		}
		for id in ["settings.export.actual", "settings.export.ynab", "settings.export.ofx", "settings.export.csv", "settings.export.json"] {
			XCTAssertTrue(app.buttons[id].isEnabled, id)
		}
		attachScreenshot(of: app, named: "settings-import-export")
		app.buttons["settings.import.ynab"].click()
		XCTAssertTrue(app.screen("settings").waitForDisappearance(), "an import closes Settings for its file panel")
	}

	@MainActor
	func testTheSidebarAreaHidesReordersAndPicksTheStartScreen() {
		let app = openSettings(group: "sidebar")
		let forecast = app.checkBoxes["settings.sidebar.forecast.shown"]
		XCTAssertTrue(forecast.waitForExistence(timeout: 5))
		forecast.click()
		app.buttons["settings.sidebar.goals.up"].click()
		XCTAssertTrue(app.popUpButtons["settings.startScreen"].exists)
		attachScreenshot(of: app, named: "settings-sidebar")
		app.buttons["settings.close"].click()
		XCTAssertTrue(app.screen("settings").waitForDisappearance())
		XCTAssertTrue(app.sidebar("budget").exists)
		XCTAssertFalse(app.sidebar("forecast").exists, "a hidden section leaves the sidebar")
		app.typeKey(",", modifierFlags: .command)
		XCTAssertTrue(app.screen("settings").waitForExistence(timeout: 5))
		app.buttons["settings.group.sidebar"].click()
		XCTAssertTrue(forecast.waitForExistence(timeout: 5))
		forecast.click()
		app.buttons["settings.close"].click()
		XCTAssertTrue(app.sidebar("forecast").waitForExistence(timeout: 5), "shown again")
	}

	@MainActor
	func testHidingTheSpentColumnTakesItOffTheBudgetScreen() {
		let app = openSettings(group: "budget")
		let spent = app.checkBoxes["settings.showsSpent"]
		XCTAssertTrue(spent.waitForExistence(timeout: 5))
		XCTAssertEqual(spent.value as? Int, 1, "on by default")
		for id in ["settings.showsBars", "settings.dense", "settings.groupsCollapsed", "settings.showHidden"] {
			XCTAssertTrue(app.checkBoxes[id].exists, id)
		}
		XCTAssertTrue(app.popUpButtons["settings.defaultMonth"].exists)
		spent.click()
		attachScreenshot(of: app, named: "settings-budget-screen")
		app.buttons["settings.close"].click()
		XCTAssertTrue(app.screen("settings").waitForDisappearance())
		XCTAssertFalse(app.screen("budget").staticTexts["Spent"].exists)
	}

	@MainActor
	func testDatesAndNumbersHoldTheDateWeekAndFiscalYearChoices() {
		let app = openSettings(group: "dates")
		for id in ["settings.dateFormat", "settings.weekStart", "settings.fiscalYear", "settings.numberFormat"] {
			XCTAssertTrue(app.popUpButtons[id].waitForExistence(timeout: 5), id)
		}
		app.popUpButtons["settings.weekStart"].click()
		app.menuItems["Monday"].click()
		XCTAssertEqual(app.popUpButtons["settings.weekStart"].value as? String, "Monday")
		attachScreenshot(of: app, named: "settings-dates")
	}

	@MainActor
	func testCelebrationsAndNudgesHoldTheRemindersAndTheExperienceLevel() {
		let app = openSettings(group: "nudges")
		let reminders = app.checkBoxes["settings.billReminders"]
		XCTAssertTrue(reminders.waitForExistence(timeout: 5))
		XCTAssertEqual(reminders.value as? Int, 1, "on by default")
		for id in ["settings.celebrate"] {
			XCTAssertTrue(app.checkBoxes[id].exists, id)
		}
		XCTAssertTrue(app.popUpButtons["settings.experience"].exists)
		XCTAssertTrue(app.buttons["settings.showTour"].exists)
		XCTAssertTrue(app.buttons["settings.resetHints"].exists)
		attachScreenshot(of: app, named: "settings-nudges")
	}

	/// New to budgeting: the Budget screen explains itself. Experienced: it doesn't.
	@MainActor
	func testTheExperienceLevelDecidesWhetherExplainersShow() {
		let new = XCUIApplication.veritas(stub: "open", ["-experienceLevel", "new"])
		XCTAssertTrue(new.screen("budget").waitForExistence(timeout: 10))
		XCTAssertTrue(new.descendants(matching: .any)["explainer"].firstMatch.waitForExistence(timeout: 5))
		attachScreenshot(of: new, named: "budget-explainers")
		new.terminate()
		let experienced = XCUIApplication.veritas(stub: "open", ["-experienceLevel", "experienced"])
		XCTAssertTrue(experienced.screen("budget").waitForExistence(timeout: 10))
		XCTAssertFalse(experienced.descendants(matching: .any)["explainer"].firstMatch.exists)
	}

	/// Depth: the Budget screen's less-used switches sit one click deeper, in More.
	@MainActor
	func testShowHiddenEnvelopesIsOneClickDeeperInMore() {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		XCTAssertFalse(app.checkBoxes["toolbar.showHidden"].exists)
		app.menuButtons["toolbar.more"].click()
		let item = app.menuItems["toolbar.showHidden"]
		XCTAssertTrue(item.waitForExistence(timeout: 5))
		item.click()
		app.typeKey(",", modifierFlags: .command)
		XCTAssertTrue(app.screen("settings").waitForExistence(timeout: 5))
		app.buttons["settings.group.budget"].click()
		let setting = app.checkBoxes["settings.showHidden"]
		XCTAssertTrue(setting.waitForExistence(timeout: 5))
		XCTAssertEqual(setting.value as? Int, 1, "the More menu item and the setting are the same switch")
	}

	@MainActor
	private func openSettings(group: String) -> XCUIApplication {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		app.screen("budget").click()
		app.typeKey(",", modifierFlags: .command)
		XCTAssertTrue(app.screen("settings").waitForExistence(timeout: 5))
		app.buttons["settings.group.\(group)"].click()
		return app
	}
}
