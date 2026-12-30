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

/// Opens an element's menu the way VO-Shift-M does and reads it, closing it at once so the test isn't held in its tracking loop.
@MainActor
enum ShownMenu {
	private final class Seen: @unchecked Sendable {
		var menu: NSMenu?
		var titles: [String] = []
	}

	static func titles(showing node: NSObject) -> (shown: Bool, titles: [String]) {
		let seen = Seen()
		let watch = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { note in
			guard let menu = note.object as? NSMenu else { return }
			seen.menu = menu
			seen.titles = menu.items.map(\.title).filter { !$0.isEmpty }
		}
		defer { NotificationCenter.default.removeObserver(watch) }
		let started = Date()
		let closer = Timer(timeInterval: 0.1, repeats: true) { _ in
			if let menu = seen.menu {
				menu.cancelTracking()
			} else if Date().timeIntervalSince(started) > 3, let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53) {
				NSApp.postEvent(escape, atStart: true)
			}
		}
		RunLoop.main.add(closer, forMode: .common)
		defer { closer.invalidate() }
		let selector = NSSelectorFromString("accessibilityPerformShowMenu")
		let showMenu = unsafeBitCast(node.method(for: selector), to: (@convention(c) (AnyObject, Selector) -> Bool).self)
		let shown = showMenu(node, selector)
		return (shown, seen.titles)
	}
}
