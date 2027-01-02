import XCTest

/// Reports against the stub (R-REP-2 to R-REP-6): every number opens its
/// transactions, placeholders stay put, and edits save back.
final class ReportsJourneyTests: XCTestCase {
	override func setUp() {
		continueAfterFailure = false
	}

	@MainActor
	func testANetProfitCellOpensItsTransactions() {
		let app = openReport("netProfit")
		let august = app.buttons["netProfit.cell.expenses.2"]
		XCTAssertTrue(august.waitForExistence(timeout: 5))
		XCTAssertTrue(august.label.hasPrefix("Expenses, August 2026"), august.label)
		attachScreenshot(of: app, named: "net-profit")
		august.click()
		let sheet = app.descendants(matching: .any)["sheet.drilldown"]
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		XCTAssertEqual(text(sheet.staticTexts["drilldown.count"]), "47 transactions")
		attachScreenshot(of: app, named: "drilldown")
		sheet.buttons["Done"].click()
		XCTAssertTrue(sheet.waitForDisappearance())

		// §10 C1: a transfer reads as it does in every register.
		app.buttons["netProfit.cell.savings.2"].click()
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		XCTAssertTrue(sheet.staticTexts["→ To Savings"].firstMatch.waitForExistence(timeout: 5))
		attachScreenshot(of: app, named: "drilldown-transfer")
		sheet.buttons["Done"].click()
		XCTAssertTrue(sheet.waitForDisappearance())
	}

	@MainActor
	func testNetProfitExpandsIntoCategoriesAndStepsWithTheGoMenu() {
		let app = openReport("netProfit")
		let expand = app.buttons["netProfit.expand.expenses"]
		XCTAssertTrue(expand.waitForExistence(timeout: 5))
		expand.click()
		XCTAssertTrue(app.buttons["netProfit.cell.expenses.rent.6"].waitForExistence(timeout: 5))
		XCTAssertTrue(app.menuBars.menuBarItems["Go"].menus.menuItems["Previous Month"].isEnabled)
		app.screen("netProfit").typeKey(.leftArrow, modifierFlags: .command)
		XCTAssertTrue(app.staticTexts["December 2025 to May 2026"].waitForExistence(timeout: 5))
		attachScreenshot(of: app, named: "net-profit-earlier")
	}

	@MainActor
	func testChoosingCustomAgainOpensTheRangeAgain() {
		let app = openReport("netProfit")
		let range = app.descendants(matching: .any)["netProfit.range"]
		let apply = app.buttons["range.apply"]
		for attempt in ["first", "again"] {
			XCTAssertTrue(range.waitForExistence(timeout: 5), "the range is in the toolbar")
			range.click()
			let custom = range.menuItems["Custom"]
			XCTAssertTrue(custom.waitForExistence(timeout: 5), "Custom is in the range menu")
			custom.click()
			XCTAssertTrue(apply.waitForExistence(timeout: 5), "choosing Custom \(attempt) opens the range")
			app.typeKey(.escape, modifierFlags: [])
			XCTAssertTrue(apply.waitForDisappearance(), "Escape closes it")
		}
	}

	@MainActor
	func testASankeyNodeOpensItsTransactions() {
		let app = openReport("sankey")
		app.screen("sankey").typeKey(.leftArrow, modifierFlags: .command)
		let dining = app.buttons["sankey.node.category.dining"]
		XCTAssertTrue(dining.waitForExistence(timeout: 5))
		XCTAssertTrue(dining.label.hasPrefix("Dining out, 401.38"), dining.label)
		attachScreenshot(of: app, named: "sankey")
		dining.click()
		let sheet = app.descendants(matching: .any)["sheet.drilldown"]
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		XCTAssertEqual(text(sheet.staticTexts["drilldown.count"]), "11 transactions")
	}

	@MainActor
	func testTheDashboardDrawsEveryWidgetAndMovesOne() {
		// D73: nothing opens in Actual. A type Veritas doesn't know is a plain card.
		let app = openReport("dashboard")
		let future = app.descendants(matching: .any)["widget.future"]
		XCTAssertTrue(present(future, in: app))
		XCTAssertEqual(future.label, "future-widget-card")
		XCTAssertTrue(app.descendants(matching: .any)["widget.salary"].descendants(matching: .any)["widget.figure"].exists, "a summary card shows its figure")
		let worth = app.descendants(matching: .any)["widget.worth"]
		let before = worth.frame
		worth.rightClick()
		app.menuItems["Move"].hover()
		app.menuItems["Down"].click()
		let moved = waitUntil { worth.frame.minY > before.minY }
		if !moved { attachScreenshot(of: app, named: "dashboard-move-failed") }
		let detail = app.descendants(matching: .any)["screen.cardDetail"].exists
		XCTAssertTrue(moved, "widget.worth \(worth.exists ? "stayed at \(worth.frame), from \(before)" : "is gone"); card detail \(detail ? "open" : "closed")")
		app.menuButtons["dashboard.more"].click()
		app.menuItems["Edit Layout"].click()
		let done = app.buttons["dashboard.done"]
		XCTAssertTrue(done.waitForExistence(timeout: 5), "Done replaces the page's menu while editing")
		attachScreenshot(of: app, named: "dashboard-editing")
		done.click()
		XCTAssertTrue(app.buttons["dashboard.add"].waitForExistence(timeout: 5), "and Add Card comes back after it")
	}

	@MainActor
	func testAnAdvancedReportSettingIsOneClickDeeperInTheEditor() {
		let app = openReport("dashboard")
		app.buttons["customReport.new"].reveal(in: app.screen("dashboard")).click()
		XCTAssertTrue(app.textFields["customReport.name"].waitForExistence(timeout: 5))
		XCTAssertFalse(app.switches["Show empty rows"].exists, "the rarely changed options start folded")
		app.buttons["customReport.more"].click()
		XCTAssertTrue(app.descendants(matching: .any)["Show empty rows"].firstMatch.waitForExistence(timeout: 5))
		attachScreenshot(of: app, named: "custom-report-more-options")
	}

	@MainActor
	func testAddingEditingAndRemovingACard() {
		let app = openReport("dashboard")
		app.buttons["dashboard.add"].click()
		let gallery = app.descendants(matching: .any)["sheet.cardGallery"]
		XCTAssertTrue(gallery.waitForExistence(timeout: 5))
		let search = gallery.textFields["cardGallery.search"]
		search.click()
		search.typeText("Summary")
		let tile = gallery.descendants(matching: .any)["cardGallery.card.summary-card"]
		XCTAssertTrue(present(tile, in: app), "the gallery finds a card by its name")
		tile.click()
		attachScreenshot(of: app, named: "card-gallery")
		gallery.buttons["cardGallery.add"].click()
		XCTAssertTrue(gallery.waitForDisappearance())
		let added = app.descendants(matching: .any)["widget.added-1"]
		XCTAssertTrue(present(added, in: app), "the new summary card is on the page")
		added.reveal(in: app.screen("dashboard")).rightClick()
		app.menuItems["Edit…"].click()
		let sheet = app.descendants(matching: .any)["sheet.cardEditor"]
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		let name = sheet.textFields["cardEditor.name"]
		name.click()
		name.typeKey("a", modifierFlags: .command)
		name.typeText("Groceries YTD")
		XCTAssertFalse(sheet.buttons["filters.add"].exists, "filters start folded under More Options")
		sheet.buttons["cardEditor.more"].click()
		sheet.buttons["filters.add"].reveal(in: sheet.scrollViews.firstMatch).click()
		let value = sheet.textFields["filters.value"]
		value.click()
		value.typeText("Groceries")
		attachScreenshot(of: app, named: "card-editor")
		sheet.buttons["editor.save"].click()
		XCTAssertTrue(sheet.waitForDisappearance())
		XCTAssertTrue(waitUntil { added.label.hasPrefix("Groceries YTD") }, added.label)
		added.rightClick()
		app.menuItems["Remove"].click()
		app.buttons["Remove"].click()
		XCTAssertTrue(added.waitForDisappearance())
	}

	@MainActor
	func testHoveringASankeyCardNodeShowsItsAmount() {
		// v18: the core's node value, where #86 showed the column percentage.
		let app = openReport("dashboard")
		let card = app.descendants(matching: .any)["widget.sankey"]
		XCTAssertTrue(present(card, in: app))
		card.click()
		XCTAssertTrue(present(app.screen("cardDetail"), in: app), "the Sankey card opens full size")
		let housing = app.descendants(matching: .any)["sankey.card"].descendants(matching: .any)
			.matching(NSPredicate(format: "label == %@", "Housing and utilities")).firstMatch
		XCTAssertTrue(housing.waitForExistence(timeout: 5))
		housing.hover()
		let readout = app.descendants(matching: .any)["sankey.readout"]
		XCTAssertTrue(readout.waitForExistence(timeout: 5))
		XCTAssertTrue(waitUntil { self.text(readout).contains("1,776.00") }, text(readout))
		XCTAssertFalse(text(readout).contains("54.6%"), text(readout))
		attachScreenshot(of: app, named: "sankey-card-node-amount")
	}

	@MainActor
	func testTheBudgetAnalysisCardSavesShowBalance() {
		// v18: Actual's showBalance, on unless the card stores false.
		let app = openReport("dashboard")
		let card = app.descendants(matching: .any)["widget.analysis"]
		XCTAssertTrue(present(card, in: app))
		card.reveal(in: app.screen("dashboard")).rightClick()
		app.menuItems["Edit…"].click()
		let sheet = app.descendants(matching: .any)["sheet.cardEditor"]
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		let toggle = sheet.descendants(matching: .any)["cardEditor.showBalance"]
		XCTAssertTrue(toggle.waitForExistence(timeout: 5))
		XCTAssertEqual("\(toggle.value ?? "")", "1", "a card that stores no showBalance shows the line")
		toggle.click()
		XCTAssertTrue(waitUntil { "\(toggle.value ?? "")" == "0" })
		attachScreenshot(of: app, named: "budget-analysis-show-balance")
		sheet.buttons["editor.save"].click()
		XCTAssertTrue(sheet.waitForDisappearance())
		card.reveal(in: app.screen("dashboard")).rightClick()
		app.menuItems["Edit…"].click()
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		XCTAssertEqual("\(sheet.descendants(matching: .any)["cardEditor.showBalance"].value ?? "")", "0", "saved off")
		sheet.buttons["editor.cancel"].click()
	}

	@MainActor
	func testPagesAreMadeRenamedAndDeleted() {
		let app = openReport("dashboard")
		let page = app.descendants(matching: .any)["dashboard.pages"]
		let field = app.textFields["namePrompt.name"]
		func choose(_ item: String) {
			app.menuButtons["dashboard.more"].click()
			app.menuItems[item].click()
		}
		XCTAssertEqual(page.value as? String, "Main")
		choose("New Page…")
		XCTAssertTrue(field.waitForExistence(timeout: 5))
		field.typeText("Taxes")
		app.buttons["namePrompt.save"].click()
		XCTAssertTrue(waitUntil { page.value as? String == "Taxes" }, "\(page.value ?? "")")
		XCTAssertTrue(present(app.descendants(matching: .any)["dashboard.empty"], in: app), "a new page starts empty")
		choose("Rename Page…")
		XCTAssertTrue(field.waitForExistence(timeout: 5))
		field.typeKey("a", modifierFlags: .command)
		field.typeText("Taxes 2026")
		app.buttons["namePrompt.save"].click()
		XCTAssertTrue(waitUntil { page.value as? String == "Taxes 2026" }, "\(page.value ?? "")")
		choose("Delete Page")
		XCTAssertTrue(waitUntil { page.value as? String == "Main" }, "\(page.value ?? "")")
		XCTAssertTrue(app.buttons["toast.undo"].waitForExistence(timeout: 5), "the toast offers Undo")
	}

	@MainActor
	func testCreatingACustomReportWithAFilter() {
		let app = openReport("dashboard")
		app.buttons["customReport.new"].reveal(in: app.screen("dashboard")).click()
		let name = app.textFields["customReport.name"]
		XCTAssertTrue(name.waitForExistence(timeout: 5))
		name.click()
		name.typeKey("a", modifierFlags: .command)
		name.typeText("Dining")
		XCTAssertFalse(app.buttons["filters.add"].exists, "filters start folded under More Options")
		app.buttons["customReport.more"].click()
		let report = app.descendants(matching: .any)["sheet.reportEditor"]
		app.buttons["filters.add"].reveal(in: report.scrollViews.firstMatch).click()
		let value = app.textFields["filters.value"]
		value.click()
		value.typeText("Dining out")
		attachScreenshot(of: app, named: "custom-report-new")
		app.buttons["editor.save"].click()
		XCTAssertTrue(name.waitForDisappearance())
		XCTAssertTrue(text(app.reportRow("custom:report-1")).contains("Dining"), text(app.buttons["reportRow.custom:report-1"]))
	}

	@MainActor
	func testEditingACustomReportSavesItBack() {
		let app = openReport("dashboard")
		app.chooseFromReportRow("custom:spending", "Edit…")
		let name = app.textFields["customReport.name"]
		XCTAssertTrue(name.waitForExistence(timeout: 5))
		name.click()
		name.typeKey("a", modifierFlags: .command)
		name.typeText("Where it went")
		attachScreenshot(of: app, named: "custom-report-editing")
		app.buttons["editor.save"].click()
		XCTAssertTrue(name.waitForDisappearance())
		XCTAssertTrue(waitUntil { self.text(app.buttons["reportRow.custom:spending"]).contains("Where it went") }, text(app.buttons["reportRow.custom:spending"]))
	}

	@MainActor
	func testTheStandardReportsAreOneClickAway() {
		let app = openReport("dashboard")
		for (report, row) in [("cashFlow", "standard.cashFlow.0.opening"), ("netWorth", "standard.netWorth.netWorth"), ("incomeVsExpense", "standard.incomeVsExpense.netProfit")] {
			app.reportRow("standard:\(report)").click()
			XCTAssertTrue(present(app.descendants(matching: .any)["report.\(report)"], in: app), report)
			XCTAssertTrue(app.descendants(matching: .any)[row].firstMatch.exists, row)
			app.buttons["report.back"].click()
			XCTAssertTrue(app.screen("dashboard").waitForExistence(timeout: 5), "Reports comes back")
		}
		app.reportRow("standard:spendingByCategory").click()
		XCTAssertTrue(app.descendants(matching: .any)["spending.total"].waitForExistence(timeout: 5))
		attachScreenshot(of: app, named: "spending-by-category")
	}

	@MainActor
	func testClickingACardOpensItsReportFullSizeWithItsEditor() {
		let app = openReport("dashboard")
		let report = app.descendants(matching: .any)["widget.report"]
		XCTAssertTrue(present(report, in: app))
		report.click()
		XCTAssertTrue(present(app.screen("cardDetail"), in: app), "the custom report card opens full size")
		XCTAssertTrue(app.descendants(matching: .any)["customReport.table"].waitForExistence(timeout: 5), "the full report has its table")
		app.buttons["customReport.edit"].click()
		XCTAssertTrue(app.textFields["customReport.name"].waitForExistence(timeout: 5), "and the report editor")
		attachScreenshot(of: app, named: "card-full-size-report")
		app.buttons["editor.cancel"].click()
		app.buttons["cardDetail.back"].click()
		let worth = app.descendants(matching: .any)["widget.worth"]
		XCTAssertTrue(present(worth, in: app), "back on the dashboard")
		worth.click()
		XCTAssertTrue(present(app.screen("cardDetail"), in: app), "the net worth card opens full size")
		app.menuButtons["cardDetail.more"].click()
		app.menuItems["Edit…"].click()
		let sheet = app.descendants(matching: .any)["sheet.cardEditor"]
		XCTAssertTrue(sheet.waitForExistence(timeout: 5), "with the card's editor")
		attachScreenshot(of: app, named: "card-full-size-net-worth")
		sheet.buttons["editor.cancel"].click()
	}

	@MainActor
	func testACardOpensFromItsMoreMenu() {
		let app = openReport("dashboard")
		let worth = app.descendants(matching: .any)["widget.worth"]
		XCTAssertTrue(present(worth, in: app))
		let more = app.menuButtons["widget.worth.more"]
		XCTAssertFalse(more.exists, "the ⋯ menu draws only on hover or keyboard focus")
		// Tab would reach it only with Keyboard navigation on, which this Mac's setting decides, so the pointer shows it.
		worth.hover()
		XCTAssertTrue(more.waitForExistence(timeout: 5), "hovering a card shows its ⋯ menu")
		more.click()
		app.menuItems["Open"].click()
		XCTAssertTrue(present(app.screen("cardDetail"), in: app), "Open in a card's ⋯ menu opens it full size")
	}

	@MainActor
	func testACustomReportLegendNamesEveryGroupAndNoId() {
		let app = openReport("dashboard")
		app.reportRow("custom:worth").click()
		let legend = app.descendants(matching: .any)["customReport.legend"]
		XCTAssertTrue(present(legend, in: app))
		XCTAssertTrue(legend.staticTexts["Checking"].exists)
		XCTAssertFalse(app.staticTexts["5b9c3f1e-7d2a-4c8b-9e61-0a4f2d7c3b18"].exists, "an empty category's id is never shown")
		attachScreenshot(of: app, named: "custom-report-legend")
	}

	@MainActor
	func testHoveringASankeyFlowLightsItAndClickingOpensItsTransactions() {
		let app = openReport("sankey")
		app.screen("sankey").typeKey(.leftArrow, modifierFlags: .command)
		let flow = app.descendants(matching: .any)["sankey.flow.categoryGroup.everyday.category.dining"]
		XCTAssertTrue(present(flow, in: app))
		let readout = app.descendants(matching: .any)["sankey.readout"]
		app.sidebar("reports").hover()
		XCTAssertTrue(readout.waitForDisappearance(), "nothing is lit until the pointer is on the graph, which opened under the Sankey row's click")
		flow.hover()
		XCTAssertTrue(readout.waitForExistence(timeout: 5))
		XCTAssertTrue(text(readout).contains("Everyday → Dining out"), text(readout))
		attachScreenshot(of: app, named: "sankey-flow-lit")
		app.descendants(matching: .any)["sankey.node.categoryGroup.housing"].hover()
		XCTAssertTrue(waitUntil { self.text(readout).contains("Housing and utilities") }, text(readout))
		flow.click()
		let sheet = app.descendants(matching: .any)["sheet.drilldown"]
		XCTAssertTrue(sheet.waitForExistence(timeout: 5))
		XCTAssertEqual(text(sheet.staticTexts["drilldown.count"]), "11 transactions")
	}

	@MainActor
	private func openReport(_ page: String) -> XCUIApplication {
		let app = XCUIApplication.veritas(stub: "open")
		XCTAssertTrue(app.buttons["envelope.groceries.budgeted"].waitForExistence(timeout: 10))
		app.sidebar("reports").click()
		XCTAssertTrue(app.screen("dashboard").waitForExistence(timeout: 5))
		switch page {
		case "dashboard": break
		default: app.reportRow(page).click()
		}
		if page != "dashboard" {
			XCTAssertTrue(app.screen(page).waitForExistence(timeout: 5))
		}
		return app
	}

	/// SwiftUI puts a combined element's text in `value` rather than `label`.
	private func text(_ element: XCUIElement) -> String {
		element.label.isEmpty ? (element.value as? String ?? "") : element.label
	}

	/// Waits for `element`; when it never shows, the hierarchy is attached as evidence.
	@MainActor
	private func present(_ element: XCUIElement, in app: XCUIApplication) -> Bool {
		if element.waitForExistence(timeout: 5) { return true }
		let tree = XCTAttachment(string: app.debugDescription)
		tree.name = "hierarchy when \(element) was missing"
		tree.lifetime = .keepAlways
		add(tree)
		attachScreenshot(of: app, named: "missing")
		return false
	}

	private func waitUntil(_ condition: @escaping () -> Bool) -> Bool {
		let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
		return XCTWaiter().wait(for: [expectation], timeout: 5) == .completed
	}
}
