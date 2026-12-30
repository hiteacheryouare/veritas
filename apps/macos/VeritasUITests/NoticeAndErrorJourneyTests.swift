import XCTest

/// Notices close and stay closed, a file that can't be saved takes the whole
/// window, and a page that can't load says so (design/layouts.md §9 and §12).
final class NoticeAndErrorJourneyTests: XCTestCase {
	override func setUp() {
		continueAfterFailure = false
	}

	@MainActor
	func testTheBackupsNoticeClosesAndStaysClosed() {
		let app = XCUIApplication.veritas(stub: "open", ["-VeritasStubNoBackupFolder", "YES"])
		XCTAssertTrue(app.screen("budget").waitForExistence(timeout: 10))
		// A bill due on the stub's pinned day has a notice of its own, so the backups notice is found by its name.
		let notice = app.descendants(matching: .any)["backupFolderBanner"]
		XCTAssertTrue(notice.waitForExistence(timeout: 5))
		attachScreenshot(of: app, named: "notice-backups")
		notice.buttons["notice.dismiss"].click()
		XCTAssertTrue(notice.waitForNonExistence(timeout: 5))
		app.typeKey("4", modifierFlags: .command)
		XCTAssertFalse(notice.waitForExistence(timeout: 2), "it doesn't come back on another page")
	}

	@MainActor
	func testAFailedSaveTakesTheWindowUntilItSaves() {
		let app = XCUIApplication.veritas(stub: "open", ["-VeritasStubTrouble", "saveFailed"])
		let trouble = app.descendants(matching: .any)["documentTrouble"]
		XCTAssertTrue(trouble.waitForExistence(timeout: 10))
		attachScreenshot(of: app, named: "trouble-save-failed")
		app.typeKey(.escape, modifierFlags: [])
		XCTAssertTrue(trouble.exists, "Esc doesn't put it away")
		XCTAssertTrue(app.buttons["trouble.tryAgain"].exists)
		XCTAssertTrue(app.buttons["trouble.saveElsewhere"].exists)
		XCTAssertTrue(app.buttons["trouble.close"].exists)
	}

	@MainActor
	func testAFileInTheTrashOffersToPutItBack() {
		let app = XCUIApplication.veritas(stub: "open", ["-VeritasStubTrouble", "inTrash"])
		XCTAssertTrue(app.buttons["trouble.putBack"].waitForExistence(timeout: 10))
		attachScreenshot(of: app, named: "trouble-in-trash")
	}

	@MainActor
	func testAPageThatCantLoadSaysSoAndTriesAgain() {
		let app = XCUIApplication.veritas(stub: "open", ["-VeritasStubFailedPages", "1"])
		let failure = app.descendants(matching: .any)["loadFailure"].firstMatch
		XCTAssertTrue(failure.waitForExistence(timeout: 10))
		attachScreenshot(of: app, named: "page-failed")
		app.buttons["loadFailure.retry"].firstMatch.click()
		XCTAssertTrue(app.buttons["envelope.groceries.budgeted"].waitForExistence(timeout: 10))
	}
}
