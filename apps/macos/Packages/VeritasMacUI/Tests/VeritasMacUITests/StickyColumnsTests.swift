import AppKit
import SwiftUI
import Testing
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// design/layouts.md §16: the budget's column names stay under the toolbar once the page
/// scrolls past them, at the same height, and let go again on the way back up.
@MainActor
@Suite(.serialized)
struct StickyColumnsTests {
	@MainActor private final class Frames {
		var columns = CGRect.null
	}

	@Test(arguments: [(1, false), (1, true), (3, false)])
	func theColumnNamesStickAndLetGo(months: Int, dense: Bool) async throws {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), preferences: InMemoryDefaults())
		workspace.chooseMonthCount(months)
		await workspace.reopen(document: StubLaunch.budgetDocument)
		await workspace.setDense(dense)
		let screen = BudgetScreenModel(workspace: workspace, month: StubBudget.month)
		let state = BudgetScroll()
		let frames = Frames()
		let window = TakeoverWindow(size: CGSize(width: 1100, height: 560)) {
			BudgetScreen(workspace: workspace, screen: screen, scroll: state)
				.environment(\.frameReported) { id, frame in if id == "budget.columns" { frames.columns = frame } }
		}
		defer { window.close() }
		try #require(await window.until { screen.sheets.count == months && !screen.groups.isEmpty && !frames.columns.isNull })
		await window.settle(0.4)
		let scroll = try #require(window.scrollViews().max { $0.frame.height < $1.frame.height })
		let rest = frames.columns
		let top = scroll.contentView.bounds.minY
		let toolbar = window.window.frame.height - window.host.frame.height
		#expect(!state.isStuck, "at the top of the page the names sit in the page")

		await move(scroll, to: top + rest.minY + 160, in: window)
		#expect(await window.until(10) { state.isStuck }, "scrolled past, the names stick")
		#expect(abs(frames.columns.minY - toolbar) <= 1, "right under the toolbar, \(toolbar) down: \(frames.columns)")
		#expect(abs(frames.columns.height - rest.height) <= 0.5, "at the same height, so no row moves")
		#expect(abs(frames.columns.width - rest.width) <= 0.5, "and over the same columns")

		await move(scroll, to: top, in: window)
		#expect(await window.until(10) { !state.isStuck }, "back at the top, they let go")
		#expect(abs(frames.columns.minY - rest.minY) <= 1, "and are where they were")
	}

	/// Ryan wants every column's name in view while scrolling, "Envelope" included, so To Budget joins it.
	@Test func stuckTheNamesKeepEnvelopeBesideToBudget() async throws {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), preferences: InMemoryDefaults())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let screen = BudgetScreenModel(workspace: workspace, month: StubBudget.month)
		await screen.load()
		let sheet = try #require(screen.sheets.first)
		let scroll = BudgetScroll()
		scroll.set(true)
		for width in [1100.0, 626.0] {
			let drawn = try DrawnText.texts(in: StickyColumns(scroll: scroll, sheet: sheet, screen: screen) {}, size: CGSize(width: width, height: 32)).joined(separator: " ")
			#expect(drawn.contains("Envelope"), "\(width): \(drawn)")
			#expect(drawn.contains(MoneyFormat().amount(sheet.toBudget)), "\(width): \(drawn)")
		}
	}

	/// The names are one header for VoiceOver, and To Budget beside them stays a button it can press.
	@Test func stuckToBudgetKeepsItsLabelHintAndPressForVoiceOver() async throws {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), preferences: InMemoryDefaults())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let screen = BudgetScreenModel(workspace: workspace, month: StubBudget.month)
		await screen.load()
		let sheet = try #require(screen.sheets.first)
		let scroll = BudgetScroll()
		scroll.set(true)
		let window = TakeoverWindow(size: CGSize(width: 1100, height: 120)) {
			StickyColumns(scroll: scroll, sheet: sheet, screen: screen) {}
		}
		defer { window.close() }
		let button = try await ConfirmButtonPressTests.find("budget.columns.toBudget", in: window)
		#expect((button.value(forKey: "accessibilityLabel") as? String)?.contains(screen.format.currency(sheet.toBudget)) == true)
		#expect(button.value(forKey: "accessibilityHelp") as? String == "Shows what you can do with it")
		try await ConfirmButtonPressTests.press("budget.columns.toBudget", in: window)
		let header = try #require(ConfirmButtonPressTests.element("budget.columns", in: window.host))
		#expect((header.value(forKey: "accessibilityLabel") as? String)?.hasPrefix("Envelope, Budgeted") == true, "the names stay one header")
	}

	@Test func theColumnNamesAreAHeaderWhileToBudgetIsntBesideThem() async throws {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), preferences: InMemoryDefaults())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let screen = BudgetScreenModel(workspace: workspace, month: StubBudget.month)
		await screen.load()
		let sheet = try #require(screen.sheets.first)
		let window = TakeoverWindow(size: CGSize(width: 1100, height: 120)) {
			StickyColumns(scroll: BudgetScroll(), sheet: sheet, screen: screen) {}
		}
		defer { window.close() }
		let header = try await ConfirmButtonPressTests.find("budget.columns", in: window)
		#expect((header.value(forKey: "accessibilityLabel") as? String)?.hasPrefix("Envelope, Budgeted") == true)
		#expect(ConfirmButtonPressTests.element("budget.columns.toBudget", in: window.host) == nil, "To Budget shows only once the header sticks")
	}

	private func move(_ scroll: NSScrollView, to y: CGFloat, in window: TakeoverWindow) async {
		scroll.contentView.scroll(to: CGPoint(x: 0, y: y))
		scroll.reflectScrolledClipView(scroll.contentView)
		await window.settle(0.4)
	}
}
