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

/// An envelope group's ⋯ draws only on hover, so VoiceOver opens the same menu on the group's head.
@MainActor
@Suite(.serialized, .processGlobals)
struct GroupMenuWithoutPointerTests {
	@Test func voiceOverOpensAGroupsMenuWithoutTheMoreButton() async throws {
		try await AppClock.$override.withValue(AppClock(day: "2026-11-15")) {
			let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), preferences: InMemoryDefaults())
			workspace.chooseMonthCount(1)
			await workspace.reopen(document: StubLaunch.budgetDocument)
			let screen = BudgetScreenModel(workspace: workspace, month: StubBudget.month)
			await screen.load()
			let window = TakeoverWindow(size: CGSize(width: 1200, height: 900)) { BudgetScreen(workspace: workspace, screen: screen) }
			defer { window.close() }
			let group = try await ConfirmButtonPressTests.find("group.everyday", in: window)
			#expect(ConfirmButtonPressTests.element("group.everyday.more", in: window.host) == nil, "the ⋯ is out of reach without the pointer")
			let menu = ShownMenu.titles(showing: group)
			#expect(menu.shown, "VO-Shift-M opens the group's menu")
			for title in ["Rename Group…", "Hide Group", "Add Note…"] {
				#expect(menu.titles.contains(title), "the menu has \(title), as the ⋯ does: \(menu.titles)")
			}
		}
	}
}

/// Asks an element for its menu the way VO-Shift-M does and reads the menu AppKit is handed,
/// without drawing it: NSMenu's pop-up methods are swapped for ones that only record it.
@MainActor
enum ShownMenu {
	nonisolated(unsafe) fileprivate static var titles: [String]?

	/// Picks `title` from the menu that `open` opens, and closes it. `false` when no menu holds it.
	static func choose(_ title: String, in window: TakeoverWindow, _ open: () -> Void) async -> Bool {
		nonisolated(unsafe) var isChosen = false
		let watch = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { note in
			nonisolated(unsafe) let opened = note.object as? NSMenu
			MainActor.assumeIsolated {
				guard let menu = opened else { return }
				let index = menu.indexOfItem(withTitle: title)
				if index >= 0 { menu.performActionForItem(at: index); isChosen = true }
				menu.cancelTracking()
			}
		}
		let finishes = window.finishesTracking(at: .zero)
		defer {
			finishes()
			NotificationCenter.default.removeObserver(watch)
		}
		open()
		return await window.until(5) { isChosen }
	}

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
