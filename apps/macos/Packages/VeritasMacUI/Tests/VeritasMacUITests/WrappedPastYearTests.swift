import AppKit
import SwiftUI
import Testing
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// A past year's tile offers Save as PDF… as a plain button, not a menu that
/// holds it (a menu draws the system bezel, which read as a chip).
@MainActor
@Suite(.serialized, .processGlobals)
struct WrappedPastYearTests {
	@Test func aPastYearSavesAsPDFFromAPlainButton() async throws {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let archive = WrappedArchiveModel(workspace: workspace, today: "2026-12-05")
		await archive.load()
		let year = try #require(archive.archived.first, "the stub budget has a past year")
		let window = TakeoverWindow(size: CGSize(width: 1280, height: 800)) { WrappedScreen(workspace: workspace, archive: archive) }
		defer { window.close() }

		let assistive = NSSelectorFromString("accessibilitySetValue:forAttribute:")
		(NSApplication.shared as NSObject).perform(assistive, with: true as NSNumber, with: "AXEnhancedUserInterface")
		var found: NSObject?
		_ = await window.until(10) {
			_ = window.window.accessibilityHitTest(window.window.convertPoint(toScreen: CGPoint(x: window.host.bounds.midX, y: window.host.bounds.midY)))
			found = ConfirmButtonPressTests.element("wrapped.pdf.\(year)", in: window.host)
			return found != nil
		}
		(NSApplication.shared as NSObject).perform(assistive, with: false as NSNumber, with: "AXEnhancedUserInterface")
		let button = try #require(found, "the tile has a Save as PDF button")
		#expect(ConfirmButtonPressTests.attribute("AXRole", of: button) as? String == "AXButton", "a button, not a menu button")
		#expect(ConfirmButtonPressTests.attribute("AXTitle", of: button) as? String == WrappedWords.saveAsPDF)
		#expect(window.center.entries.isEmpty)

		try await ConfirmButtonPressTests.press("wrapped.pdf.\(year)", in: window)

		#expect(await window.until { window.center.entries.count == 1 }, "one press opens the PDF dialog for \(year)")
	}
}
