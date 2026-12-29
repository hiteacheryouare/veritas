import XCTest

/// R-IO-0, D53, D56: the first launch and File, New Budget are one full-window
/// conversation. It forks on where the person comes from and how much they
/// know, ends on the Budget screen, and can be replayed from Help.
final class OnboardingJourneyTests: XCTestCase {
	override func setUp() {
		continueAfterFailure = false
	}

	@MainActor
	func testFirstLaunchIsTheConversationAndReturnContinuesEveryStep() {
		let app = XCUIApplication.veritas(stub: "empty", ["-VeritasOnboarding", "YES"])
		let next = app.buttons["onboarding.continue"]
		XCTAssertTrue(next.waitForExistence(timeout: 10))
		XCTAssertFalse(app.buttons["newBudget"].exists, "the conversation replaces the welcome screen")
		attachScreenshot(of: app, named: "onboarding-1-hello")

		app.typeKey(.return, modifierFlags: [])
		XCTAssertTrue(app.buttons["onboarding.source.fresh"].waitForExistence(timeout: 5), "Return continues")
		XCTAssertTrue(app.buttons["onboarding.source.actual"].exists)
		XCTAssertTrue(app.buttons["onboarding.source.bankFile"].exists, "the bank file tile is offered now that bank import is built")
		attachScreenshot(of: app, named: "onboarding-2-source")
		app.typeKey(.return, modifierFlags: [])

		XCTAssertTrue(app.buttons["onboarding.experience.new"].waitForExistence(timeout: 5))
		attachScreenshot(of: app, named: "onboarding-3-experience")
		app.typeKey(.return, modifierFlags: [])

		XCTAssertTrue(app.descendants(matching: .any)["onboarding.lesson.toBudget"].waitForExistence(timeout: 5), "newcomers get the lesson")
		let consequence = app.descendants(matching: .any)["onboarding.lesson.consequence"]
		XCTAssertFalse(next.isEnabled, "each step waits for a choice")
		for (index, choice) in ["spread", "billFromSavings", "groceriesFromFun", "halfRent", "repairFromSavings", "keepLeftovers"].enumerated() {
			let tile = app.buttons["onboarding.lesson.choice.\(choice)"]
			XCTAssertTrue(tile.waitForExistence(timeout: 5), choice)
			tile.click()
			XCTAssertTrue(consequence.waitForExistence(timeout: 5), "\(choice) says what it did")
			attachScreenshot(of: app, named: "onboarding-4-lesson-\(index + 1)")
			if choice != "keepLeftovers" { next.click() }
		}
		XCTAssertTrue(app.descendants(matching: .any)["onboarding.lesson.lookBack"].exists, "the last step looks back on the choices")
		next.click()

		XCTAssertTrue(app.textFields["onboarding.name"].waitForExistence(timeout: 5))
		attachScreenshot(of: app, named: "onboarding-5-basics")
		app.typeKey(.return, modifierFlags: [])
		XCTAssertTrue(app.textFields["onboarding.paycheck"].waitForExistence(timeout: 5))
		attachScreenshot(of: app, named: "onboarding-6-income")
		app.typeKey(.return, modifierFlags: [])
		XCTAssertTrue(app.buttons["onboarding.retirement"].waitForExistence(timeout: 5))
		app.typeKey(.return, modifierFlags: [])
		XCTAssertTrue(app.textFields["onboarding.account.name"].firstMatch.waitForExistence(timeout: 5))
		attachScreenshot(of: app, named: "onboarding-7-accounts")
		next.click()
		XCTAssertTrue(app.buttons["onboarding.envelope.Rent"].waitForExistence(timeout: 10))
		attachScreenshot(of: app, named: "onboarding-8-envelopes")
		next.click()

		XCTAssertTrue(app.descendants(matching: .any)["onboarding.assign.toBudget"].waitForExistence(timeout: 10))
		attachScreenshot(of: app, named: "onboarding-9-assign")
		app.buttons["onboarding.later"].click()
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		XCTAssertTrue(app.descendants(matching: .any)["setupBanner"].waitForExistence(timeout: 5), "skipping leaves the offer on the Budget screen")
		attachScreenshot(of: app, named: "onboarding-10-budget")
	}

	@MainActor
	func testAnExperiencedPersonSkipsTheLesson() {
		let app = XCUIApplication.veritas(stub: "empty", ["-VeritasOnboarding", "YES"])
		XCTAssertTrue(app.buttons["onboarding.continue"].waitForExistence(timeout: 10))
		app.typeKey(.return, modifierFlags: [])
		app.typeKey(.return, modifierFlags: [])
		let experienced = app.buttons["onboarding.experience.experienced"]
		XCTAssertTrue(experienced.waitForExistence(timeout: 5))
		experienced.click()
		app.typeKey(.return, modifierFlags: [])
		XCTAssertTrue(app.textFields["onboarding.name"].waitForExistence(timeout: 5))
		XCTAssertFalse(app.descendants(matching: .any)["onboarding.lesson.toBudget"].exists)
	}

	@MainActor
	func testComingFromActualImportsThenAsksForConfirmation() {
		let app = XCUIApplication.veritas(stub: "empty", ["-VeritasOnboarding", "YES"])
		XCTAssertTrue(app.buttons["onboarding.continue"].waitForExistence(timeout: 10))
		app.typeKey(.return, modifierFlags: [])
		let actual = app.buttons["onboarding.source.actual"]
		XCTAssertTrue(actual.waitForExistence(timeout: 5))
		actual.click()
		app.typeKey(.return, modifierFlags: [])
		let choose = app.buttons["onboarding.import.choose"]
		XCTAssertTrue(choose.waitForExistence(timeout: 5))
		XCTAssertFalse(app.buttons["onboarding.continue"].exists, "nothing to confirm before a file is read")
		choose.click()
		XCTAssertTrue(app.descendants(matching: .any)["onboarding.found.accounts"].waitForExistence(timeout: 10), "what was found")
		attachScreenshot(of: app, named: "onboarding-import-found")
		app.buttons["onboarding.continue"].click()
		XCTAssertTrue(app.buttons["onboarding.experience.some"].waitForExistence(timeout: 5), "an import asks about envelopes too")
		app.buttons["onboarding.experience.some"].click()
		app.buttons["onboarding.continue"].click()
		XCTAssertTrue(app.descendants(matching: .any)["onboarding.readyLine"].waitForExistence(timeout: 5))
		app.buttons["onboarding.continue"].click()
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		XCTAssertFalse(app.descendants(matching: .any)["setupBanner"].exists, "an import has nothing left to set up")
	}

	@MainActor
	func testComingFromYnabRunsTheYnabSheetThenAsksForConfirmation() {
		let app = XCUIApplication.veritas(stub: "empty", ["-VeritasOnboarding", "YES"])
		let element = { (id: String) in app.descendants(matching: .any)[id] }
		XCTAssertTrue(app.buttons["onboarding.continue"].waitForExistence(timeout: 10))
		app.typeKey(.return, modifierFlags: [])
		let ynab = app.buttons["onboarding.source.ynab"]
		XCTAssertTrue(ynab.waitForExistence(timeout: 5), "the YNAB tile")
		let line = "The .zip or CSV files from its export"
		XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", line, line)).firstMatch.exists, "the tile's line")
		ynab.click()
		app.typeKey(.return, modifierFlags: [])
		let choose = app.buttons["onboarding.import.choose"]
		XCTAssertTrue(choose.waitForExistence(timeout: 5))
		choose.click()
		XCTAssertTrue(element("sheet.ynabImport").waitForExistence(timeout: 5), "the existing YNAB sheet opens over onboarding")
		XCTAssertTrue(element("ynab.currency").exists, "its first step asks for the currency, so onboarding doesn't")
		app.buttons["ynab.cancel"].click()
		XCTAssertTrue(element("sheet.ynabImport").waitForDisappearance())
		XCTAssertTrue(app.buttons["onboarding.source.ynab"].waitForExistence(timeout: 5), "cancelling returns to the source question")

		app.buttons["onboarding.source.ynab"].click()
		app.typeKey(.return, modifierFlags: [])
		XCTAssertTrue(app.buttons["onboarding.import.choose"].waitForExistence(timeout: 5))
		app.buttons["onboarding.import.choose"].click()
		XCTAssertTrue(element("sheet.ynabImport").waitForExistence(timeout: 5))
		element("ynab.currency").click()
		app.menuItems["US Dollar (USD)"].click()
		XCTAssertTrue(app.buttons["ynab.continue"].waitForEnabled())
		app.buttons["ynab.continue"].click()
		XCTAssertTrue(element("ynab.account.0.type").waitForExistence(timeout: 5))
		app.buttons["ynab.acceptSuggested"].click()
		element("ynab.account.0.type").click()
		app.menuItems["Checking"].click()
		XCTAssertTrue(app.buttons["ynab.continue"].waitForEnabled())
		app.buttons["ynab.continue"].click()
		XCTAssertTrue(element("ynab.incomeQuestion").waitForExistence(timeout: 5))
		element("ynab.income").click()
		app.menuItems["None of these is income"].click()
		XCTAssertTrue(app.buttons["ynab.continue"].waitForEnabled())
		app.buttons["ynab.continue"].click()
		XCTAssertTrue(app.buttons["ynab.create"].waitForEnabled())
		app.buttons["ynab.create"].click()

		XCTAssertTrue(element("onboarding.found.accounts").waitForExistence(timeout: 10), "what was found, to confirm")
		attachScreenshot(of: app, named: "onboarding-ynab-found")
		app.buttons["onboarding.continue"].click()
		XCTAssertTrue(app.buttons["onboarding.experience.some"].waitForExistence(timeout: 5), "an import asks about envelopes too")
		app.buttons["onboarding.experience.some"].click()
		app.buttons["onboarding.continue"].click()
		XCTAssertTrue(element("onboarding.readyLine").waitForExistence(timeout: 5))
		app.buttons["onboarding.continue"].click()
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		XCTAssertFalse(element("setupBanner").exists, "an import has nothing left to set up")
	}

	@MainActor
	func testNewBudgetFromTheWelcomeScreenWalksToAnOpenBudget() {
		let app = XCUIApplication.veritas(stub: "empty")
		XCTAssertTrue(app.buttons["newBudget"].waitForExistence(timeout: 10))
		XCTAssertTrue(app.buttons["importFromActual"].exists)
		app.startBudget(from: "newBudget")
		app.createBudgetThroughOnboarding(named: "Household", account: "Everyday", balance: "2140.18", asksAboutFolder: false)
		XCTAssertTrue(app.sidebar("account.new-0").exists)
		attachScreenshot(of: app, named: "new-budget-opened")
	}

	@MainActor
	func testABankFileImportsIntoTheNewBudgetAndAsksForConfirmation() {
		let app = XCUIApplication.veritas(stub: "empty", ["-VeritasOnboarding", "YES"])
		let next = app.buttons["onboarding.continue"]
		XCTAssertTrue(next.waitForExistence(timeout: 10))
		next.click()
		let bank = app.buttons["onboarding.source.bankFile"]
		XCTAssertTrue(bank.waitForExistence(timeout: 5), "the bank file tile")
		bank.click()
		next.click()
		let experienced = app.buttons["onboarding.experience.experienced"]
		XCTAssertTrue(experienced.waitForExistence(timeout: 5))
		experienced.click()
		next.click()
		XCTAssertTrue(app.textFields["onboarding.name"].waitForExistence(timeout: 5))
		next.click()
		XCTAssertTrue(app.textFields["onboarding.paycheck"].waitForExistence(timeout: 5))
		next.click()
		XCTAssertTrue(app.buttons["onboarding.retirement"].waitForExistence(timeout: 5))
		next.click()
		XCTAssertTrue(app.textFields["onboarding.account.name"].firstMatch.waitForExistence(timeout: 5))
		next.click()
		XCTAssertTrue(app.buttons["onboarding.envelope.Rent"].waitForExistence(timeout: 10))
		next.click()

		let choose = app.buttons["onboarding.bankFile.choose"]
		XCTAssertTrue(choose.waitForExistence(timeout: 10), "the bank file step follows the envelopes")
		attachScreenshot(of: app, named: "onboarding-bank-file")
		choose.click()
		XCTAssertTrue(app.descendants(matching: .any)["sheet.import"].waitForExistence(timeout: 10), "the review comes before anything is added")
		app.buttons["import.apply"].click()
		XCTAssertTrue(app.descendants(matching: .any)["sheet.import"].waitForDisappearance())
		let result = app.staticTexts["onboarding.bankFile.result"]
		XCTAssertTrue(result.waitForExistence(timeout: 5), "what was added is said back")
		attachScreenshot(of: app, named: "onboarding-bank-file-added")
		next.click()
		XCTAssertTrue(app.descendants(matching: .any)["onboarding.assign.toBudget"].waitForExistence(timeout: 10))
	}

	@MainActor
	func testTheBudgetScreenOffersToFinishAndTheOfferGoesAway() {
		let app = XCUIApplication.veritas(stub: "empty")
		app.startBudget(from: "newBudget")
		app.createBudgetThroughOnboarding(named: "Household", asksAboutFolder: false)
		let banner = app.descendants(matching: .any)["setupBanner"]
		XCTAssertTrue(banner.waitForExistence(timeout: 5))
		banner.buttons.firstMatch.click()
		let toBudget = app.descendants(matching: .any)["onboarding.assign.toBudget"]
		XCTAssertTrue(toBudget.waitForExistence(timeout: 10), "the offer opens the assignment")
		XCTAssertFalse(app.buttons["onboarding.back"].exists || app.buttons["onboarding.later"].exists, "there is no earlier step, and no second chance to skip")
		app.buttons["onboarding.close"].click()
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 5))
	}

	@MainActor
	func testClosingEarlyReturnsToTheWelcomeScreen() {
		let app = XCUIApplication.veritas(stub: "empty")
		app.startBudget(from: "newBudget")
		XCTAssertTrue(app.buttons["onboarding.experience.experienced"].waitForExistence(timeout: 5))
		app.typeKey(.escape, modifierFlags: [])
		XCTAssertTrue(app.buttons["onboarding.continue"].waitForDisappearance())
		XCTAssertTrue(app.buttons["newBudget"].exists)
	}

	@MainActor
	func testHelpReplaysTheLessonWithoutTouchingTheBudget() {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		app.menuBars.menuBarItems["Help"].click()
		app.menuItems["Replay the Budgeting Lesson"].click()
		XCTAssertTrue(app.descendants(matching: .any)["onboarding.lesson.toBudget"].waitForExistence(timeout: 5))
		let choice = app.buttons["onboarding.lesson.choice.spread"]
		XCTAssertTrue(choice.waitForExistence(timeout: 5))
		choice.click()
		XCTAssertTrue(app.descendants(matching: .any)["onboarding.lesson.consequence"].waitForExistence(timeout: 5))
		attachScreenshot(of: app, named: "lesson-replay")
		app.buttons["onboarding.close"].click()
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 5))
	}

	@MainActor
	func testHelpShowsTheTourAgain() {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		XCTAssertFalse(app.groups["tour.card"].exists)
		app.menuBars.menuBarItems["Help"].click()
		app.menuItems["Show the Tour Again"].click()
		XCTAssertTrue(app.groups["tour.card"].waitForExistence(timeout: 10))
	}

	@MainActor
	func testCelebrationsAndNudgesResetsTheHints() {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		app.screen("budget").click()
		app.typeKey(",", modifierFlags: .command)
		XCTAssertTrue(app.screen("settings").waitForExistence(timeout: 5))
		app.buttons["settings.group.nudges"].click()
		let reset = app.buttons["settings.resetHints"]
		XCTAssertTrue(reset.waitForExistence(timeout: 5))
		XCTAssertTrue(reset.isEnabled)
		attachScreenshot(of: app, named: "settings-hints")
	}
}

/// The same journey against the real core (R-IO-0): the budget is created from
/// the pinned template in a scratch folder, and the sidebar shows what the
/// core placed where.
final class RealCoreNewBudgetTests: XCTestCase {
	override func setUp() {
		continueAfterFailure = false
	}

	@MainActor
	func testANewBudgetIsCreatedByTheCoreWithItsAccounts() {
		let app = XCUIApplication()
		app.launchArguments = ["-ApplePersistenceIgnoreState", "YES", "-VeritasRealCore", "YES"]
		app.launch()
		app.startBudget(from: "newBudget")

		let next = app.buttons["onboarding.continue"]
		let experienced = app.buttons["onboarding.experience.experienced"]
		XCTAssertTrue(experienced.waitForExistence(timeout: 10), "New Budget opens on the experience question")
		experienced.click()
		next.click()

		let name = app.textFields["onboarding.name"]
		XCTAssertTrue(name.waitForExistence(timeout: 5))
		name.click()
		name.typeKey("a", modifierFlags: .command)
		name.typeText("UI test budget")
		let currency = app.popUpButtons["onboarding.currency"]
		XCTAssertTrue(waitUntil { currency.isEnabled })
		currency.click()
		app.menuItems["US Dollar (USD)"].click()
		attachScreenshot(of: app, named: "real-core-1-basics")
		next.click()

		let paycheck = app.textFields["onboarding.paycheck"]
		XCTAssertTrue(paycheck.waitForExistence(timeout: 5))
		paycheck.click()
		paycheck.typeText("2,000")
		next.click()

		let retirement = app.buttons["onboarding.retirement"]
		XCTAssertTrue(retirement.waitForExistence(timeout: 5))
		retirement.click()
		next.click()

		let accountName = app.textFields["onboarding.account.name"].firstMatch
		XCTAssertTrue(accountName.waitForExistence(timeout: 5))
		let balance = app.textFields["onboarding.account.balance"].firstMatch
		balance.click()
		balance.typeText("2,000+140.18")
		app.buttons["onboarding.addAccount"].click()
		let cardName = app.textFields.matching(identifier: "onboarding.account.name").element(boundBy: 4)
		cardName.click()
		cardName.typeText("Everyday card")
		let cardType = app.popUpButtons.matching(identifier: "onboarding.account.type").element(boundBy: 4)
		cardType.click()
		app.menuItems["Credit card"].click()
		let cardBalance = app.textFields.matching(identifier: "onboarding.account.balance").element(boundBy: 4)
		cardBalance.click()
		cardBalance.typeText("612.33")
		attachScreenshot(of: app, named: "real-core-2-accounts")
		next.click()

		XCTAssertTrue(app.buttons["onboarding.envelope.Rent"].waitForExistence(timeout: 15))
		let window = app.windows.firstMatch
		XCTAssertTrue(window.frame.contains(next.frame) && next.isHittable, "Continue is inside the window: \(next.frame) in \(window.frame)")
		next.click()
		let toBudget = app.descendants(matching: .any)["onboarding.assign.toBudget"]
		XCTAssertTrue(toBudget.waitForExistence(timeout: 15))
		XCTAssertTrue(window.frame.contains(next.frame) && next.isHittable, "Open Your Budget is inside the window: \(next.frame) in \(window.frame)")
		let rest = app.buttons["onboarding.assign.rest"]
		XCTAssertTrue(rest.waitForExistence(timeout: 5))
		rest.click()
		XCTAssertTrue(waitUntil { toBudget.label == "To Budget: $0.00" }, "the core says To Budget is $0: \(toBudget.label)")
		attachScreenshot(of: app, named: "real-core-3-assigned")
		next.click()

		app.declineWatchingTheFolder()
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 15))
		XCTAssertFalse(app.descendants(matching: .any)["setupBanner"].exists, "assigned, so nothing is left to offer")
		attachScreenshot(of: app, named: "real-core-3-opened")
		XCTAssertTrue(app.staticTexts["Cash"].exists)
		XCTAssertTrue(app.staticTexts["Credit"].exists)
		XCTAssertTrue(app.staticTexts["Investments & other assets"].exists, "the 401(k)")
		let checking = sidebarAccount(named: "Checking", in: app)
		XCTAssertTrue(checking.exists)
		XCTAssertTrue(text(of: checking).contains("2,140.18"), text(of: checking))
		let visa = sidebarAccount(named: "Everyday card", in: app)
		XCTAssertTrue(visa.exists)
		XCTAssertTrue(text(of: visa).contains("612.33"), text(of: visa))
	}

	/// BL-5: the typical paycheck becomes one expected income bill, made by the
	/// core, and To Budget waits until it is marked Received. The preview beside the
	/// question shows the answers as they are typed.
	@MainActor
	func testThePaycheckAnswerBecomesAnExpectedBillInBills() {
		let app = XCUIApplication()
		app.launchArguments = ["-ApplePersistenceIgnoreState", "YES", "-VeritasRealCore", "YES"]
		app.launch()
		app.startBudget(from: "newBudget")
		let next = app.buttons["onboarding.continue"]
		let experienced = app.buttons["onboarding.experience.experienced"]
		XCTAssertTrue(experienced.waitForExistence(timeout: 10))
		experienced.click()
		next.click()

		let name = app.textFields["onboarding.name"]
		XCTAssertTrue(name.waitForExistence(timeout: 5))
		name.click()
		name.typeKey("a", modifierFlags: .command)
		name.typeText("Paycheck test budget")
		XCTAssertTrue(app.staticTexts["Paycheck test budget"].waitForExistence(timeout: 5), "the preview shows the name as it is typed")
		next.click()

		let paycheck = app.textFields["onboarding.paycheck"]
		XCTAssertTrue(paycheck.waitForExistence(timeout: 5))
		paycheck.click()
		paycheck.typeText("0")
		next.click()
		XCTAssertTrue(app.staticTexts["Enter an amount more than zero, or leave this blank."].waitForExistence(timeout: 5))
		paycheck.typeKey("a", modifierFlags: .command)
		paycheck.typeText("2,400.50")
		app.buttons["onboarding.cadence.everyTwoWeeks"].click()
		XCTAssertFalse(app.datePickers["onboarding.payday"].exists, "no date until the person says they know it")
		app.switches["onboarding.payday.picks"].click()
		XCTAssertTrue(app.datePickers["onboarding.payday"].waitForExistence(timeout: 5))
		XCTAssertTrue(app.descendants(matching: .any)["onboarding.payday.readBack"].waitForExistence(timeout: 5), "today is a payday the core accepts")
		attachScreenshot(of: app, named: "paycheck-1-income")
		next.click()
		XCTAssertTrue(app.buttons["onboarding.retirement"].waitForExistence(timeout: 5))
		next.click()
		XCTAssertTrue(app.textFields["onboarding.account.name"].firstMatch.waitForExistence(timeout: 5))
		next.click()
		XCTAssertTrue(app.buttons["onboarding.envelope.Rent"].waitForExistence(timeout: 15))
		next.click()
		let toBudget = app.descendants(matching: .any)["onboarding.assign.toBudget"]
		XCTAssertTrue(toBudget.waitForExistence(timeout: 15))
		XCTAssertFalse(toBudget.label.contains("2,400.50"), "an unpaid paycheck never reaches To Budget: \(toBudget.label)")
		attachScreenshot(of: app, named: "paycheck-2-assign")
		next.click()

		app.declineWatchingTheFolder()
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 15))
		app.sidebar("bills").click()
		XCTAssertTrue(app.screen("bills").waitForExistence(timeout: 5))
		XCTAssertTrue(app.staticTexts["Paycheck"].waitForExistence(timeout: 5), "one income bill named Paycheck")
		attachScreenshot(of: app, named: "paycheck-3-bills")
	}

	/// Back and ⌘[ return a step, the progress line moves with each answer,
	/// and the hello screen never speaks as "I".
	@MainActor
	func testTheConversationGoesBackAndNeverSaysI() {
		let app = XCUIApplication.veritas(stub: "empty", ["-VeritasOnboarding", "YES"])
		XCTAssertTrue(app.buttons["onboarding.continue"].waitForExistence(timeout: 10))
		XCTAssertTrue(app.staticTexts["Let's set up your budget"].exists)
		for text in app.staticTexts.allElementsBoundByIndex.map(\.label) {
			XCTAssertNil(text.range(of: #"\bI('m|'ll)?\b"#, options: .regularExpression), text)
		}
		app.typeKey(.return, modifierFlags: [])
		XCTAssertTrue(app.buttons["onboarding.source.fresh"].waitForExistence(timeout: 5))
		let progress = app.descendants(matching: .any)["onboarding.progress"]
		XCTAssertTrue(progress.exists, "the progress line shows once the questions start")
		let start = String(describing: progress.value)
		app.typeKey(.return, modifierFlags: [])
		XCTAssertTrue(app.buttons["onboarding.experience.new"].waitForExistence(timeout: 5))
		XCTAssertNotEqual(String(describing: progress.value), start, "the progress line moved")
		app.buttons["onboarding.back"].click()
		XCTAssertTrue(app.buttons["onboarding.source.fresh"].waitForExistence(timeout: 5), "Back returns a step")
		app.typeKey("[", modifierFlags: .command)
		XCTAssertTrue(app.staticTexts["Let's set up your budget"].waitForExistence(timeout: 5), "⌘[ goes back too")
	}

	/// The other first-launch way in, end to end: Actual's export picked in the open panel, imported by the core.
	@MainActor
	func testImportingAnActualExportOpensItThroughTheCore() {
		let export = URL(filePath: #filePath)
			.deletingLastPathComponent()
			.appending(path: "../../../fixtures/synthetic/small.zip")
			.standardizedFileURL
		XCTAssertTrue(FileManager.default.fileExists(atPath: export.path), export.path)
		let app = XCUIApplication()
		app.launchArguments = ["-ApplePersistenceIgnoreState", "YES", "-VeritasRealCore", "YES"]
		app.launch()
		app.startBudget(from: "importFromActual")

		let panel = app.sheets.firstMatch
		XCTAssertTrue(panel.waitForExistence(timeout: 10), "the open panel")
		app.typeKey("g", modifierFlags: [.command, .shift])
		let path = panel.textFields.firstMatch
		XCTAssertTrue(path.waitForExistence(timeout: 5), "Go to Folder")
		path.typeText(export.path + "\r")
		XCTAssertTrue(waitUntil { panel.buttons["Open"].isEnabled })
		panel.buttons["Open"].click()

		app.declineWatchingTheFolder()
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 15))
		attachScreenshot(of: app, named: "real-core-imported")
		XCTAssertTrue(sidebarAccount(named: "Checking", in: app).exists)
		XCTAssertTrue(sidebarAccount(named: "Savings", in: app).exists)
	}

	private func waitUntil(_ condition: @escaping () -> Bool) -> Bool {
		let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
		return XCTWaiter().wait(for: [expectation], timeout: 10) == .completed
	}

	/// A sidebar row reads as one element, and SwiftUI puts a combined row's
	/// text in its value, not its label. Real accounts have core ids, so the
	/// row is found by name.
	@MainActor
	private func sidebarAccount(named name: String, in app: XCUIApplication) -> XCUIElement {
		app.descendants(matching: .any)
			.matching(NSPredicate(format: "identifier BEGINSWITH 'sidebar.account.' AND (label CONTAINS %@ OR value CONTAINS %@)", name, name))
			.firstMatch
	}

	@MainActor
	private func text(of element: XCUIElement) -> String {
		[element.label, element.value as? String].compactMap(\.self).joined(separator: " ")
	}

	/// Walks the fresh path to the backups step with the quickest answers.
	@MainActor
	private func walkToBackups(_ app: XCUIApplication) {
		let next = app.buttons["onboarding.continue"]
		XCTAssertTrue(next.waitForExistence(timeout: 10), "hello")
		next.click()
		XCTAssertTrue(app.buttons["onboarding.source.fresh"].waitForExistence(timeout: 5), "source")
		next.click()
		let experienced = app.buttons["onboarding.experience.experienced"]
		XCTAssertTrue(experienced.waitForExistence(timeout: 5), "experience")
		experienced.click()
		next.click()
		XCTAssertTrue(app.textFields["onboarding.name"].waitForExistence(timeout: 5), "basics")
		next.click()
		XCTAssertTrue(app.textFields["onboarding.paycheck"].waitForExistence(timeout: 5), "income")
		next.click()
		XCTAssertTrue(app.buttons["onboarding.retirement"].waitForExistence(timeout: 5), "paycheck savings")
		next.click()
		XCTAssertTrue(app.textFields["onboarding.account.name"].firstMatch.waitForExistence(timeout: 5), "accounts")
		next.click()
		XCTAssertTrue(app.buttons["onboarding.envelope.Rent"].waitForExistence(timeout: 15), "envelopes")
		next.click()
	}

	@MainActor
	func testChoosingABackupFolderComesBeforeTheLastStepAndSkipsItAfterwards() {
		let app = XCUIApplication.veritas(stub: "empty", ["-VeritasOnboarding", "YES", "-VeritasStubNoBackupFolder", "YES"])
		walkToBackups(app)
		let choose = app.buttons["onboarding.backups.choose"]
		XCTAssertTrue(choose.waitForExistence(timeout: 10), "backups")
		XCTAssertTrue(app.buttons["onboarding.backups.skip"].exists)
		XCTAssertFalse(app.buttons["onboarding.continue"].exists, "nothing to continue with until a folder is chosen or the step is skipped")
		attachScreenshot(of: app, named: "onboarding-backups")
		choose.click()
		let chosen = app.staticTexts["onboarding.backups.chosen"]
		XCTAssertTrue(chosen.waitForExistence(timeout: 5))
		XCTAssertTrue(app.text(of: chosen).contains("/Users/Shared/Budgets/Backups"))
		attachScreenshot(of: app, named: "onboarding-backups-chosen")
		app.buttons["onboarding.continue"].click()
		XCTAssertTrue(app.descendants(matching: .any)["onboarding.assign.toBudget"].waitForExistence(timeout: 10))
		app.buttons["onboarding.later"].click()
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		XCTAssertFalse(app.descendants(matching: .any)["backupFolderBanner"].exists, "a folder was chosen")
	}

	@MainActor
	func testSkippingTheBackupStepLeavesABannerThatAsksAgain() {
		let app = XCUIApplication.veritas(stub: "empty", ["-VeritasOnboarding", "YES", "-VeritasStubNoBackupFolder", "YES"])
		walkToBackups(app)
		let skip = app.buttons["onboarding.backups.skip"]
		XCTAssertTrue(skip.waitForExistence(timeout: 10))
		skip.click()
		XCTAssertTrue(app.descendants(matching: .any)["onboarding.assign.toBudget"].waitForExistence(timeout: 10), "skipping moves on")
		app.buttons["onboarding.later"].click()
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		let banner = app.descendants(matching: .any)["backupFolderBanner"]
		XCTAssertTrue(banner.waitForExistence(timeout: 5), "no folder, so the window keeps asking")
		attachScreenshot(of: app, named: "onboarding-backups-skipped-banner")
		app.buttons["backupFolderBannerAction"].click()
		XCTAssertTrue(banner.waitForDisappearance())
	}
}
