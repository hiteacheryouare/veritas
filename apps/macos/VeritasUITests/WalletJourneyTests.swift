import XCTest

/// The Wallet against the real core (docs/finance/wallet.md, design/layouts.md §22), in a budget
/// made through New Budget in a scratch folder. The only card number typed is all zeros.
final class WalletJourneyTests: XCTestCase {
	override func setUp() {
		continueAfterFailure = false
	}

	@MainActor
	func testAGiftCardFromAddingItToUsingItUpAndPuttingItAway() {
		let app = openWallet()
		addGiftCard("Corner Coffee", holding: "24.50", in: app)
		attachScreenshot(of: app, named: "wallet-one-card")

		let tile = card("Corner Coffee", in: app)
		tile.rightClick()
		app.menuItems["Record a Purchase…"].click()
		let sheet = element("sheet.cardMoney", in: app)
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		type("24.50", into: sheet.textFields["cardMoney.amount"])
		XCTAssertTrue(waitUntil { app.text(of: self.element("cardMoney.summary", in: app)).contains("24.50") }, "it says what will be written first")
		sheet.buttons["cardMoney.save"].click()
		XCTAssertTrue(sheet.waitForDisappearance())

		XCTAssertTrue(app.staticTexts["You used all of Corner Coffee."].waitForExistence(timeout: 10), "the notice comes after the lamp")
		attachScreenshot(of: app, named: "wallet-used-up")
		app.buttons["wallet.usedUp.putAway"].click()
		let confirm = app.buttons["card.putAway.confirm"]
		XCTAssertTrue(confirm.waitForExistence(timeout: 5))
		confirm.click()
		XCTAssertTrue(app.staticTexts["Put away Corner Coffee"].waitForExistence(timeout: 5))
		XCTAssertTrue(tile.waitForDisappearance(), "it leaves for the closed Used Up lane")
		app.buttons["toast.undo"].click()
		XCTAssertTrue(card("Corner Coffee", in: app).waitForExistence(timeout: 5), "Undo brings it back")
	}

	/// A press shorter than the lamp's 0.3 seconds is a click.
	@MainActor
	func testAClickOnTheCardsArtOpensTheDesignsAndAHoldLightsIt() {
		let app = openWallet()
		addGiftCard("Corner Coffee", holding: "24.50", in: app)
		card("Corner Coffee", in: app).click()
		XCTAssertTrue(app.screen("card").waitForExistence(timeout: 5))
		let art = element("card.art", in: app)
		let designs = element("sheet.cardDesigns", in: app)

		art.press(forDuration: 1.5)
		XCTAssertFalse(designs.waitForExistence(timeout: 2), "letting go of the lamp opens nothing")
		art.click()
		XCTAssertTrue(designs.waitForExistence(timeout: 5), "a click changes the design")
		app.buttons["cardDesigns.cancel"].click()
		XCTAssertTrue(designs.waitForDisappearance())

		app.menuButtons["card.more"].click()
		app.menuItems["Turn On the Lamp"].click()
		attachScreenshot(of: app, named: "card-lamp-on")
		app.menuButtons["card.more"].click()
		XCTAssertTrue(app.menuItems["Turn Off the Lamp"].waitForExistence(timeout: 5))
		app.menuItems["Turn Off the Lamp"].click()
	}

	@MainActor
	func testTheKeyboardMovesBetweenCardsAndOpensTheirMenu() {
		let app = openWallet()
		addGiftCard("Corner Coffee", holding: "24.50", in: app)
		addGiftCard("Harbor Books", holding: "75", in: app)
		let (coffee, books) = (card("Corner Coffee", in: app), card("Harbor Books", in: app))

		coffee.click()
		XCTAssertTrue(app.screen("card").waitForExistence(timeout: 5))
		app.typeKey("[", modifierFlags: .command)
		XCTAssertTrue(app.screen("wallet").waitForExistence(timeout: 5))
		app.typeKey(.leftArrow, modifierFlags: [])
		app.typeKey(.leftArrow, modifierFlags: [])
		XCTAssertTrue(waitUntil { coffee.isSelected }, "the arrows stop at the first card")
		app.typeKey(.rightArrow, modifierFlags: [])
		XCTAssertTrue(waitUntil { books.isSelected && !coffee.isSelected })

		app.typeKey(.return, modifierFlags: .control)
		let purchase = app.menuItems["Record a Purchase…"]
		XCTAssertTrue(purchase.waitForExistence(timeout: 5), "Control-Return opens the card's menu")
		attachScreenshot(of: app, named: "wallet-keyboard-menu", wholeScreen: true)
		app.typeKey(.escape, modifierFlags: [])

		app.typeKey(.leftArrow, modifierFlags: [.command, .option])
		XCTAssertTrue(waitUntil { books.frame.minX < coffee.frame.minX }, "Option-Command-Left moves the card itself")
		app.typeKey(.return, modifierFlags: [])
		XCTAssertTrue(app.screen("card").waitForExistence(timeout: 5), "Return opens the card")
	}

	@MainActor
	func testTheMenuBarAndCommandKReachACardsMoney() {
		let app = openWallet()
		addGiftCard("Corner Coffee", holding: "24.50", in: app)
		app.sidebar("budget").click()
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 5))
		app.menuBars.menuBarItems["Transactions"].click()
		XCTAssertFalse(app.menuBars.menuItems["Update Balance…"].isEnabled, "no card is open")
		app.typeKey(.escape, modifierFlags: [])
		app.typeKey(.escape, modifierFlags: [])

		app.openPalette()
		app.typeText("Corner")
		let action = element("palette.row.Record a Purchase", in: app)
		XCTAssertTrue(action.waitForExistence(timeout: 5))
		attachScreenshot(of: app, named: "palette-card")
		action.click()
		let sheet = element("sheet.cardMoney", in: app)
		XCTAssertTrue(sheet.waitForExistence(timeout: 5), "it opens over the card's own page")
		sheet.buttons["cardMoney.cancel"].click()
		XCTAssertTrue(sheet.waitForDisappearance())
		XCTAssertTrue(app.screen("card").exists)

		app.menuBars.menuBarItems["Transactions"].click()
		app.menuBars.menuItems["Update Balance…"].click()
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		XCTAssertTrue(app.staticTexts["cardMoney.summary"].waitForExistence(timeout: 5))
		type("20", into: sheet.textFields["cardMoney.amount"])
		XCTAssertTrue(waitUntil { app.text(of: self.element("cardMoney.summary", in: app)).contains("4.50") })
		sheet.buttons["cardMoney.save"].click()
		XCTAssertTrue(sheet.waitForDisappearance())
		XCTAssertTrue(waitUntil { app.text(of: self.element("card.figure", in: app)).contains("20.00") })
	}

	@MainActor
	func testACardNumberIsHiddenUntilItsPasswordOpensIt() {
		let app = openWallet()
		addGiftCard("Corner Coffee", holding: "24.50", number: "0000000000000000", in: app)
		let password = element("sheet.cardPassword", in: app)
		XCTAssertTrue(password.waitForExistence(timeout: 5), "the first number asks for a password")
		type("paper lantern owl", into: element("cardPassword.new", in: app))
		type("paper lantern owl", into: element("cardPassword.again", in: app))
		app.buttons["cardPassword.submit"].click()
		XCTAssertTrue(password.waitForDisappearance())

		card("Corner Coffee", in: app).click()
		XCTAssertTrue(app.screen("card").waitForExistence(timeout: 5))
		XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Number, hidden'")).firstMatch.waitForExistence(timeout: 5))
		app.menuButtons["card.more"].click()
		app.menuItems["Lock Card Details"].click()
		app.buttons["card.number.show"].click()
		XCTAssertTrue(password.waitForExistence(timeout: 5), "a locked number asks first")
		type("not the password", into: element("cardPassword.current", in: app))
		app.buttons["cardPassword.submit"].click()
		XCTAssertTrue(element("cardPassword.problem", in: app).waitForExistence(timeout: 10))
		type("paper lantern owl", into: element("cardPassword.current", in: app))
		app.buttons["cardPassword.submit"].click()
		XCTAssertTrue(password.waitForDisappearance())
		XCTAssertTrue(
			app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Number, 0 0 0 0'")).firstMatch.waitForExistence(timeout: 5),
			"VoiceOver reads it a digit at a time"
		)
	}

	@MainActor
	private func openWallet() -> XCUIApplication {
		let app = XCUIApplication()
		app.launchArguments = ["-ApplePersistenceIgnoreState", "YES", "-VeritasRealCore", "YES"]
		app.launch()
		app.startBudget(from: "newBudget")
		app.createBudgetThroughOnboarding(named: "Household", account: "Everyday", balance: "500")
		app.sidebar("wallet").click()
		XCTAssertTrue(app.screen("wallet").waitForExistence(timeout: 5))
		return app
	}

	/// From the empty page's button for the first card, and the toolbar's after that.
	@MainActor
	private func addGiftCard(_ name: String, holding balance: String, number: String? = nil, in app: XCUIApplication) {
		let first = app.buttons["wallet.empty.add"]
		(first.exists ? first : app.buttons["wallet.add"]).click()
		let sheet = element("sheet.cardForm", in: app)
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		type(name, into: sheet.textFields["cardForm.name"])
		type(balance, into: sheet.textFields["cardForm.balance"])
		let source = sheet.popUpButtons["cardForm.source"]
		if source.value as? String != "Already had it" { source.choose("Already had it") }
		if let number {
			let field = sheet.textFields["cardForm.number"]
			field.reveal(in: sheet)
			type(number, into: field)
		}
		let save = sheet.buttons["cardForm.save"]
		XCTAssertTrue(save.waitForEnabled())
		save.click()
		if number == nil { XCTAssertTrue(card(name, in: app).waitForExistence(timeout: 10), "\(name) is in the Wallet") }
	}

	@MainActor
	private func card(_ name: String, in app: XCUIApplication) -> XCUIElement {
		app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'wallet.card.' AND label BEGINSWITH %@", name)).firstMatch
	}

	@MainActor
	private func element(_ id: String, in app: XCUIApplication) -> XCUIElement {
		app.descendants(matching: .any)[id]
	}

	@MainActor
	private func type(_ text: String, into field: XCUIElement) {
		XCTAssertTrue(field.waitForExistence(timeout: 5))
		field.click()
		field.typeKey("a", modifierFlags: .command)
		field.typeText(text)
	}

	private func waitUntil(_ condition: @escaping () -> Bool) -> Bool {
		let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
		return XCTWaiter().wait(for: [expectation], timeout: 10) == .completed
	}
}
