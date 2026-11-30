import XCTest

/// R-ACC: an account's picture and a category's emoji, against the stub. The
/// stub gets the initials and the suggestions from the real core's functions.
final class AccountIdentityJourneyTests: XCTestCase {
	override func setUp() {
		continueAfterFailure = false
	}

	@MainActor
	func testAnAccountShowsItsInitialsUntilAPictureIsChosen() {
		let app = openChecking()
		XCTAssertTrue(picture(app).waitForExistence(timeout: 5))
		XCTAssertEqual(pictureKind(app), "monogram.CH", "the default is the initials of Checking")
		XCTAssertEqual(picture(app).label, "Change picture for Checking", "VoiceOver hears the account, not the initials")
		attachScreenshot(of: app, named: "identity-monogram")
	}

	@MainActor
	func testPickingAnEmojiReplacesTheInitials() {
		let app = openChecking()
		let sheet = openPicker(app)
		sheet.buttons["identity.tab.emoji"].click()
		let field = sheet.textFields["identity.emoji.field"]
		XCTAssertTrue(field.waitForExistence(timeout: 5))
		field.click()
		field.typeText("🏦")
		sheet.buttons["identity.emoji.apply"].click()
		XCTAssertTrue(sheet.waitForDisappearance())
		XCTAssertTrue(waitUntil { self.pictureKind(app) == "emoji.🏦" })
		XCTAssertFalse(picture(app).label.contains("🏦"), "the emoji is never spoken")
		attachScreenshot(of: app, named: "identity-emoji")
	}

	@MainActor
	func testPickingABundledLogoFoundByItsAlias() {
		let app = openChecking()
		let sheet = openPicker(app)
		sheet.buttons["identity.tab.logo"].click()
		let search = sheet.textFields["identity.logo.search"]
		XCTAssertTrue(search.waitForExistence(timeout: 5))
		search.click()
		search.typeText("bofa")
		let logo = sheet.descendants(matching: .any)["identity.logo.bank-of-america"]
		XCTAssertTrue(logo.waitForExistence(timeout: 5), "BofA finds Bank of America")
		XCTAssertFalse(sheet.descendants(matching: .any)["identity.logo.chase"].exists, "the search narrows the grid")
		attachScreenshot(of: app, named: "identity-logo-search")
		logo.click()
		XCTAssertTrue(sheet.waitForDisappearance())
		XCTAssertTrue(waitUntil { self.pictureKind(app) == "logo.bank-of-america" })
		XCTAssertEqual(picture(app).value as? String, "Bank of America", "a logo is spoken as the bank's name")
		attachScreenshot(of: app, named: "identity-logo")
	}

	@MainActor
	func testUploadingAnImageShowsItAndInitialsComeBack() {
		let upload = URL(filePath: #filePath)
			.deletingLastPathComponent()
			.appending(path: "Fixtures/identity-upload.png")
			.standardizedFileURL
		XCTAssertTrue(FileManager.default.fileExists(atPath: upload.path), upload.path)
		let app = openChecking()
		let sheet = openPicker(app)
		sheet.buttons["identity.tab.image"].click()
		sheet.buttons["identity.image.choose"].click()

		let panel = app.sheets.containing(.button, identifier: "Open").firstMatch
		XCTAssertTrue(panel.waitForExistence(timeout: 10), "the open panel")
		app.typeKey("g", modifierFlags: [.command, .shift])
		let path = panel.textFields.firstMatch
		XCTAssertTrue(path.waitForExistence(timeout: 5), "Go to Folder")
		path.typeText(upload.path + "\r")
		XCTAssertTrue(waitUntil { panel.buttons["Open"].isEnabled })
		panel.buttons["Open"].click()

		XCTAssertTrue(sheet.waitForDisappearance())
		XCTAssertTrue(waitUntil { self.pictureKind(app) == "image" })
		attachScreenshot(of: app, named: "identity-image")

		openPicker(app).buttons["identity.initials"].click()
		XCTAssertTrue(waitUntil { self.pictureKind(app) == "monogram.CH" })
	}

	@MainActor
	func testACategoryShowsItsSuggestedEmojiAndTheUserCanChangeOrClearIt() {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.buttons["envelope.groceries.budgeted"].waitForExistence(timeout: 10))
		XCTAssertTrue(emoji(app, "groceries", "🛒").waitForExistence(timeout: 5), "Groceries suggests 🛒")
		XCTAssertTrue(emoji(app, "gas", "⛽").exists, "Gas suggests ⛽")
		attachScreenshot(of: app, named: "identity-category-suggested")

		app.descendants(matching: .any)["envelope.groceries"].rightClick()
		contextItem(app, "Change Emoji…")?.click()
		let sheet = app.descendants(matching: .any)["sheet.categoryEmoji"]
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		let field = sheet.textFields["categoryEmoji.field"]
		field.click()
		field.typeText("🥕")
		sheet.buttons["categoryEmoji.apply"].click()
		XCTAssertTrue(sheet.waitForDisappearance())
		XCTAssertTrue(waitUntil { self.emoji(app, "groceries", "🥕").exists })

		app.descendants(matching: .any)["envelope.groceries"].rightClick()
		contextItem(app, "Change Emoji…")?.click()
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		sheet.buttons["categoryEmoji.none"].click()
		XCTAssertTrue(sheet.waitForDisappearance())
		XCTAssertTrue(waitUntil { !self.anyEmoji(app, "groceries").exists }, "cleared means none, not the suggestion")
	}

	/// The picture button's identifier carries which kind it shows, so a test
	/// can tell them apart without VoiceOver ever speaking it.
	@MainActor
	private func picture(_ app: XCUIApplication) -> XCUIElement {
		app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'account.picture.'")).firstMatch
	}

	@MainActor
	private func pictureKind(_ app: XCUIApplication) -> String {
		String(picture(app).identifier.dropFirst("account.picture.".count))
	}

	@MainActor
	private func emoji(_ app: XCUIApplication, _ category: String, _ glyph: String) -> XCUIElement {
		app.descendants(matching: .any)["envelope.\(category).emoji.\(glyph)"]
	}

	@MainActor
	private func anyEmoji(_ app: XCUIApplication, _ category: String) -> XCUIElement {
		app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "envelope.\(category).emoji.")).firstMatch
	}

	@MainActor
	private func openPicker(_ app: XCUIApplication) -> XCUIElement {
		picture(app).click()
		let sheet = app.descendants(matching: .any)["sheet.accountIdentity"]
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		return sheet
	}

	@MainActor
	private func openChecking() -> XCUIApplication {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.buttons["envelope.groceries.budgeted"].waitForExistence(timeout: 10))
		app.sidebar("account.checking").click()
		XCTAssertTrue(app.screen("register").waitForExistence(timeout: 5))
		return app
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
