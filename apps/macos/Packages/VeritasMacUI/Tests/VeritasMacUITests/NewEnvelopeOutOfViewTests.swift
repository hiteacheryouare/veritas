import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// Budget › Add Envelope… with the chosen group far below the fold: its
/// New Envelope prompt opens straight away, on one month and on several,
/// and so does the first group's once the page has scrolled down.
@MainActor
@Suite(.serialized)
struct NewEnvelopeOutOfViewTests {
	@Test(arguments: [(1000.0, 1), (1780.0, 6)])
	func thePromptOpensForAGroupScrolledOutOfView(width: Double, months: Int) async throws {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), preferences: InMemoryDefaults())
		workspace.chooseMonthCount(months)
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let screen = BudgetScreenModel(workspace: workspace, month: StubBudget.month)
		let window = TakeoverWindow(size: CGSize(width: width, height: 320)) { BudgetScreen(workspace: workspace, screen: screen) }
		defer {
			popovers().forEach { $0.orderOut(nil) }
			window.close()
		}
		try #require(await window.until { screen.sheets.count == months && !screen.groups.isEmpty })
		await window.settle(0.5)
		let scroll = try #require(window.scrollViews().max { $0.frame.height < $1.frame.height })
		scroll.contentView.scroll(to: .zero)
		scroll.reflectScrolledClipView(scroll.contentView)
		await window.settle(0.3)
		let visible = scroll.contentView.bounds.height
		let page = try #require(scroll.documentView).frame.height
		try #require(page > visible * 2, "the page is far taller than the window: \(page) in \(visible)")
		let last = try #require(screen.groupsForNewEnvelopes.last)

		screen.newEnvelopeRequest = last.id

		#expect(await window.until(10) { prompt() != nil }, "the New Envelope prompt for \(last.name) opens")
		#expect(screen.newEnvelopeRequest == nil, "the group's row took the request")

		popovers().forEach { $0.orderOut(nil) }
		await window.settle(0.3)
		let first = try #require(screen.groupsForNewEnvelopes.first)
		screen.newEnvelopeRequest = first.id
		#expect(await window.until(10) { prompt() != nil }, "and the page scrolls back up for \(first.name)")
	}

	private func popovers() -> [NSWindow] {
		NSApp.windows.filter { $0.isVisible && String(describing: type(of: $0)).contains("Popover") }
	}

	private func prompt() -> NSTextField? {
		popovers().lazy.compactMap { $0.contentView.flatMap { TakeoverWindow.textField(in: $0) { $0.placeholderString == "Name" } } }.first
	}
}
