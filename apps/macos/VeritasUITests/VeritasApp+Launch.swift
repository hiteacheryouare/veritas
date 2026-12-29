import XCTest

extension XCUIApplication {
	/// The day the stub was authored for; the app reads it instead of the clock, so no test depends on the date it runs on.
	static let pinnedToday = "2026-11-15"

	/// Launches against the in-app stub instead of the core, with no restored windows.
	static func veritas(stub: String, today: String = pinnedToday, _ extra: [String] = []) -> XCUIApplication {
		let app = XCUIApplication()
		app.launchArguments = ["-ApplePersistenceIgnoreState", "YES", "-VeritasStub", stub, "-VeritasToday", today] + extra
		app.launch()
		return app
	}

	func screen(_ id: String) -> XCUIElement {
		descendants(matching: .any)["screen.\(id)"]
	}

	/// A takeover confirm. Veritas draws its dialogs in the window, so they aren't `sheets`.
	var takeoverConfirm: XCUIElement {
		descendants(matching: .any)["takeover.confirm"]
	}

	/// Opens Go to Anything with ⌘K and waits until its field takes the keys.
	@discardableResult
	func openPalette(file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
		typeKey("k", modifierFlags: .command)
		return paletteFieldTakingKeys(file: file, line: line)
	}

	@discardableResult
	func paletteFieldTakingKeys(file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
		let field = textFields["palette.field"]
		XCTAssertTrue(field.waitForExistence(timeout: 5), "Go to Anything opens", file: file, line: line)
		let focused = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasKeyboardFocus == true"), object: field)
		XCTAssertEqual(XCTWaiter().wait(for: [focused], timeout: 5), .completed, "Go to Anything's field takes the keys", file: file, line: line)
		return field
	}

	func sidebar(_ id: String) -> XCUIElement {
		descendants(matching: .any)["sidebar.\(id)"]
	}

	/// An item in one of the File menu's submenus, such as Import › From YNAB…, with the menus open to it.
	func fileMenuItem(_ submenu: String, _ item: String) -> XCUIElement {
		menuBars.menuBarItems["File"].click()
		let parent = menuBars.menuItems[submenu]
		XCTAssertTrue(parent.waitForExistence(timeout: 5), submenu)
		parent.hover()
		let choice = parent.menuItems[item]
		XCTAssertTrue(choice.waitForExistence(timeout: 5), item)
		return choice
	}

	/// Picks how to start on the first screen, then continues.
	func startBudget(from tile: String, file: StaticString = #filePath, line: UInt = #line) {
		let choice = buttons[tile]
		XCTAssertTrue(choice.waitForExistence(timeout: 10), tile, file: file, line: line)
		choice.click()
		let next = buttons["importFrom.continue"]
		XCTAssertTrue(next.waitForEnabled(), "Continue goes on with \(tile)", file: file, line: line)
		next.click()
	}

	/// Walks New Budget's conversation, which opens on the experience question,
	/// with the quickest answers, to the Budget screen.
	/// `account` renames the first account row; the rest of the answers are the defaults.
	func createBudgetThroughOnboarding(named name: String, account: String? = nil, balance: String? = nil, currency: String? = nil, asksAboutFolder: Bool = true, timeout: TimeInterval = 15) {
		let next = buttons["onboarding.continue"]
		let experienced = buttons["onboarding.experience.experienced"]
		XCTAssertTrue(experienced.waitForExistence(timeout: 10), "experience")
		XCTAssertFalse(buttons["onboarding.source.fresh"].exists, "New Budget skips the source question")
		experienced.click()
		next.click()
		let field = textFields["onboarding.name"]
		XCTAssertTrue(field.waitForExistence(timeout: 5), "basics")
		field.click()
		field.typeKey("a", modifierFlags: .command)
		field.typeText(name)
		if let currency {
			let picker = popUpButtons["onboarding.currency"]
			let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: picker)
			XCTAssertEqual(XCTWaiter().wait(for: [enabled], timeout: 10), .completed)
			picker.click()
			menuItems[currency].click()
		}
		next.click()
		XCTAssertTrue(textFields["onboarding.paycheck"].waitForExistence(timeout: 5), "income")
		next.click()
		XCTAssertTrue(buttons["onboarding.retirement"].waitForExistence(timeout: 5), "paycheck savings")
		next.click()
		let accountName = textFields["onboarding.account.name"].firstMatch
		XCTAssertTrue(accountName.waitForExistence(timeout: 5), "accounts")
		if let account {
			accountName.click()
			accountName.typeKey("a", modifierFlags: .command)
			accountName.typeText(account)
		}
		if let balance {
			let field = textFields["onboarding.account.balance"].firstMatch
			field.click()
			field.typeText(balance)
		}
		next.click()
		XCTAssertTrue(buttons["onboarding.envelope.Rent"].waitForExistence(timeout: timeout), "envelopes")
		next.click()
		XCTAssertTrue(buttons["onboarding.later"].waitForExistence(timeout: timeout), "assign")
		buttons["onboarding.later"].click()
		// A new budget asks about watching its folder as onboarding ends (D85
		// section 4), over the page. A stub library without folder grants has no folder to ask about.
		if asksAboutFolder {
			declineWatchingTheFolder(timeout: timeout)
		}
		XCTAssertTrue(screen("budget").waitForExistence(timeout: timeout), "\(name) opens")
	}

	/// A budget that's new to this Mac asks about watching its folder, over the page.
	func declineWatchingTheFolder(timeout: TimeInterval = 15) {
		let deny = buttons["folderGrant.deny"]
		XCTAssertTrue(deny.waitForExistence(timeout: timeout), "a budget new to this Mac asks about watching its folder")
		deny.click()
		XCTAssertTrue(deny.waitForDisappearance(), "the folder question closes")
	}

	/// The words an element reads, whether the system put them in its label or its value,
	/// or for a pop-up such as the budget switcher, its title.
	func text(of element: XCUIElement) -> String {
		let words = [element.label, element.value as? String].compactMap(\.self).filter { !$0.isEmpty }
		return words.isEmpty ? element.title : words.joined(separator: " ")
	}

	/// A row under Reports' cards: `netProfit`, `standard:cashFlow`, or `custom:` and the report's id.
	func reportRow(_ report: String) -> XCUIElement {
		buttons["reportRow.\(report)"].reveal(in: screen("dashboard"))
	}

	/// One of the items in a report row's ⋯ menu.
	func chooseFromReportRow(_ report: String, _ item: String) {
		reportRow(report)
		menuButtons["reportRow.\(report).more"].click()
		let choice = menuItems[item]
		XCTAssertTrue(choice.waitForExistence(timeout: 5), item)
		choice.click()
	}

	/// The toolbar's segments between pages that share one sidebar item:
	/// Bills and Rules, Forecast and What-ifs, and Reports' tabs.
	func switchPage(to title: String) {
		let switcher = descendants(matching: .any)["toolbar.pages"]
		XCTAssertTrue(switcher.waitForExistence(timeout: 5), "the page switcher")
		let segment = switcher.buttons[title]
		XCTAssertTrue(segment.waitForExistence(timeout: 5), title)
		segment.click()
	}
}

extension XCUIElement {
	/// Picks `title` from this pop-up's menu. A click on an item below a long menu's
	/// fold can land on the item beside it, so the keys scroll the item into view
	/// first; the menu's highlight can't be read, but where its items sit can.
	func choose(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
		for _ in 0..<2 where value as? String != title {
			click()
			let menu = descendants(matching: .menu).firstMatch
			let item = menu.menuItems[title]
			XCTAssertTrue(item.waitForExistence(timeout: 5), "the menu lists \(title)", file: file, line: line)
			for _ in 0..<40 where !menu.frame.insetBy(dx: 0, dy: 4).contains(item.frame) {
				XCUIApplication().typeKey(.downArrow, modifierFlags: [])
			}
			item.click()
			let chosen = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in self.value as? String == title }, object: nil)
			_ = XCTWaiter().wait(for: [chosen], timeout: 5)
		}
		XCTAssertEqual(value as? String, title, "the pop-up reads what was chosen", file: file, line: line)
	}

	/// Whether this Mac's scroll wheel moves content the way a finger would
	/// (System Settings, Natural scrolling). macOS's default is on.
	static var scrollsNaturally: Bool {
		UserDefaults.standard.object(forKey: "com.apple.swipescrolldirection") as? Bool ?? true
	}

	/// Scrolls `area` until this element can be clicked, and returns it. Use it
	/// for anything below or above the fold instead of letting a click scroll:
	/// XCUITest's own scroll to visible goes the wrong way when Natural
	/// scrolling is off. The first scroll follows that setting, and when a
	/// scroll moves nothing, the next goes the other way. `below` says where
	/// to look while the element isn't built yet, as in a lazy stack. An element
	/// clipped by a dialog's scroll view still reads as hittable, so its center
	/// must also sit inside `area`.
	@discardableResult
	func reveal(in area: XCUIElement, below: Bool = true, tries: Int = 16, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
		let natural = Self.scrollsNaturally
		var down = below
		if exists, !isShown(in: area) {
			down = frame.midY > area.frame.midY
		}
		var flips = 0
		for _ in 0..<tries {
			if exists, isShown(in: area) { return self }
			let before = scrollPosition(in: area)
			area.scroll(byDeltaX: 0, deltaY: (down == natural ? -400 : 400))
			let after = scrollPosition(in: area)
			if after != nil, after == before {
				down.toggle()
				flips += 1
			}
		}
		XCTAssertTrue(
			exists && isShown(in: area),
			"\(self) is still not hittable after \(tries) scrolls of \(area) (Natural scrolling \(natural ? "on" : "off"), \(flips) reversals)",
			file: file,
			line: line
		)
		return self
	}

	private func isShown(in area: XCUIElement) -> Bool {
		isHittable && area.frame.contains(CGPoint(x: frame.midX, y: frame.midY))
	}

	/// Where `area` is scrolled to, read from its scroll bar or, without one,
	/// from where this element sits. Nil when neither can be read.
	private func scrollPosition(in area: XCUIElement) -> String? {
		let bar = area.descendants(matching: .scrollBar).firstMatch
		if bar.exists, let value = bar.value {
			return "bar \(value)"
		}
		return exists ? "frame \(frame.minY)" : nil
	}

	func waitForDisappearance(timeout: TimeInterval = 5) -> Bool {
		let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: self)
		return XCTWaiter().wait(for: [gone], timeout: timeout) == .completed
	}
}

extension XCTestCase {
	/// An open menu sits outside the window, so `wholeScreen` captures it too.
	/// With a second display there's no picture: XCTest can't take one of a window there, and the main screen may show something private.
	@MainActor
	func attachScreenshot(of app: XCUIApplication, named name: String, wholeScreen: Bool = false) {
		guard XCUIScreen.screens.count == 1 else { return }
		let screenshot = wholeScreen ? XCUIScreen.main.screenshot() : app.windows.firstMatch.screenshot()
		let attachment = XCTAttachment(screenshot: screenshot)
		attachment.name = name
		attachment.lifetime = .keepAlways
		add(attachment)
	}
}
