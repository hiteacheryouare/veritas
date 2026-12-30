import AppKit
import SwiftUI
import Testing
import VeritasKit
@testable import VeritasMacUI

/// A Reports card's ⋯ draws only on hover, so VoiceOver reaches the same things on the card itself:
/// its Open action and its context menu.
@MainActor
@Suite(.serialized, .processGlobals)
struct CardActionsWithoutPointerTests {
	@Test func voiceOverOpensACardAndFindsItsMenuWithoutTheMoreButton() async throws {
		try await AppClock.$override.withValue(AppClock(day: "2026-11-15")) {
			let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
			await workspace.reopen(document: StubLaunch.budgetDocument)
			workspace.go(to: .screen(.reports))
			let dashboard = DashboardModel(workspace: workspace)
			await dashboard.load()
			let window = TakeoverWindow(size: CGSize(width: 1200, height: 800)) { DashboardScreen(workspace: workspace, model: dashboard) }
			defer { window.close() }
			let card = try #require(try await ConfirmButtonPressTests.find("widget.worth", in: window) as? NSObject)
			#expect(ConfirmButtonPressTests.element("widget.worth.more", in: window.host) == nil, "the ⋯ is out of reach without the pointer")
			let menu = ShownMenu.titles(showing: card)
			#expect(menu.shown, "VO-Shift-M opens the card's menu")
			for title in ["Open", ReportCardWords.edit, ReportCardWords.duplicate, ReportCardWords.remove] {
				#expect(menu.titles.contains(title), "the menu has \(title), as the ⋯ does: \(menu.titles)")
			}
			let custom = card.perform(NSSelectorFromString("accessibilityCustomActions"))?.takeUnretainedValue() as? [NSAccessibilityCustomAction] ?? []
			let open = try #require(custom.first { $0.name == "Open" }, "the card offers Open: \(custom.map(\.name))")
			#expect(workspace.pageBack == nil)
			_ = open.handler?()
			#expect(await window.until(5) { workspace.pageBack != nil }, "Open opens the card full size")
		}
	}
}

/// Asks an element for its menu the way VO-Shift-M does and reads the menu AppKit is handed,
/// without drawing it: NSMenu's pop-up methods are swapped for ones that only record it.
@MainActor
enum ShownMenu {
	nonisolated(unsafe) fileprivate static var titles: [String]?

	static func titles(showing node: NSObject) -> (shown: Bool, titles: [String]) {
		titles = nil
		let swaps: [(AnyClass, Selector, Selector)] = [
			(NSMenu.self, #selector(NSMenu.popUp(positioning:at:in:)), #selector(NSMenu.recordPopUp(positioning:at:in:))),
			(object_getClass(NSMenu.self)!, #selector(NSMenu.popUpContextMenu(_:with:for:)), #selector(NSMenu.recordContextMenu(_:with:for:))),
			(object_getClass(NSMenu.self)!, #selector(NSMenu.popUpContextMenu(_:with:for:with:)), #selector(NSMenu.recordContextMenu(_:with:for:with:)))
		]
		let swap = { for (owner, original, recorder) in swaps { method_exchangeImplementations(class_getInstanceMethod(owner, original)!, class_getInstanceMethod(owner, recorder)!) } }
		swap()
		defer { swap() }
		let selector = NSSelectorFromString("accessibilityPerformShowMenu")
		let showMenu = unsafeBitCast(node.method(for: selector), to: (@convention(c) (AnyObject, Selector) -> Bool).self)
		let shown = showMenu(node, selector)
		return (shown && titles != nil, titles ?? [])
	}
}

extension NSMenu {
	fileprivate func record() {
		ShownMenu.titles = items.map(\.title).filter { !$0.isEmpty }
	}

	@objc fileprivate func recordPopUp(positioning item: NSMenuItem?, at location: NSPoint, in view: NSView?) -> Bool {
		record()
		return true
	}

	@objc fileprivate class func recordContextMenu(_ menu: NSMenu, with event: NSEvent, for view: NSView) {
		menu.record()
	}

	@objc fileprivate class func recordContextMenu(_ menu: NSMenu, with event: NSEvent, for view: NSView, with font: NSFont?) {
		menu.record()
	}
}
