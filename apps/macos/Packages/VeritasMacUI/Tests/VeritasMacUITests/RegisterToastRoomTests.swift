import AppKit
import SwiftUI
import Testing
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// The first toast on a register's page adds room under the table's last row, as it does on every other page (design/layouts.md §10).
@MainActor
@Suite(.serialized, .processGlobals)
struct RegisterToastRoomTests {
	enum Register: CaseIterable { case account, combined }

	private struct Page {
		let window: UnshownWindow
		let table: NSTableView
		let scroll: NSScrollView

		/// Where the last row ends, up from the bottom of the page.
		@MainActor var underLastRow: CGFloat {
			let row = scroll.convert(table.rect(ofRow: table.numberOfRows - 1), from: table)
			return scroll.bounds.height - row.maxY
		}

		@MainActor func scrollToEnd() { table.scroll(CGPoint(x: 0, y: table.frame.height + 1000)) }
	}

	private func workspace() async -> WorkspaceModel {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		return workspace
	}

	private func settle(_ window: UnshownWindow, _ what: Comment, until done: () -> Bool) async throws {
		for _ in 0..<250 where !done() {
			window.host.layoutSubtreeIfNeeded()
			try await Task.sleep(for: .milliseconds(20))
		}
		try #require(done(), what)
	}

	private func open(_ content: some View, size: CGSize, toasts: ToastCenter, rows: Int) async throws -> Page {
		let window = UnshownWindow(size: size) { content.modifier(ToastClearance()).environment(toasts) }
		var table: NSTableView? { TakeoverWindow.views(in: window.host, of: RegisterNSTable.self).first }
		try await settle(window, "the table has its rows") { table?.numberOfRows == rows && (table?.enclosingScrollView?.frame.height ?? 0) > 0 }
		let found = try #require(table)
		return Page(window: window, table: found, scroll: try #require(found.enclosingScrollView))
	}

	@Test(arguments: Register.allCases)
	func theLastRowScrollsClearOfAToast(register: Register) async throws {
		let workspace = await workspace(), toasts = ToastCenter.held()
		let model = RegisterModel(workspace: workspace, scope: register == .account ? .account(accountId: "checking") : .all)
		await model.load()
		let screen = register == .account
			? AnyView(AccountRegisterScreen(workspace: workspace, accountID: "checking", register: model))
			: AnyView(CombinedRegisterScreen(workspace: workspace, kind: .all, register: model))
		let page = try await open(screen, size: CGSize(width: 1026, height: 748), toasts: toasts, rows: model.total)
		defer { page.window.close() }
		try await Task.sleep(for: .milliseconds(200))
		page.window.host.layoutSubtreeIfNeeded()
		let frame = page.scroll.convert(page.scroll.bounds, to: page.window.host)
		page.scrollToEnd()
		#expect(page.underLastRow < Spacing.s3, "no toast has shown, so the rows end the page")
		let before = page.underLastRow

		toasts.show("Deleted the transaction", icon: .deleted) {}
		try await settle(page.window, "the table takes the room") { page.scroll.contentInsets.bottom > 0 }
		#expect(page.underLastRow == before, "the toast leaves the rows where they are")
		#expect(page.scroll.convert(page.scroll.bounds, to: page.window.host) == frame, "and the table")
		page.scrollToEnd()
		#expect(page.underLastRow == before + Size.controlLarge + 2 * Spacing.s5)

		toasts.clear()
		for _ in 0..<10 {
			page.window.host.layoutSubtreeIfNeeded()
			try await Task.sleep(for: .milliseconds(20))
		}
		#expect(page.underLastRow == before + Size.controlLarge + 2 * Spacing.s5, "the room stays until the page is left")
	}

	@Test func theLeastTableStillEndsOnARow() async throws {
		let workspace = await workspace(), toasts = ToastCenter.held()
		toasts.show("Deleted the transaction", icon: .deleted) {}
		let model = RegisterModel(workspace: workspace, scope: .account(accountId: "checking"))
		await model.load()
		let page = try await open(RegisterTable(model: model, open: { _ in }, delete: { _ in }), size: CGSize(width: 674, height: 104), toasts: toasts, rows: model.total)
		defer { page.window.close() }
		try await settle(page.window, "the table takes the room") { page.scroll.contentInsets.bottom > 0 }
		page.scrollToEnd()
		let row = page.scroll.convert(page.table.rect(ofRow: page.table.numberOfRows - 1), from: page.table)
		let header = try #require(page.table.headerView).frame.height
		#expect(row.maxY - header >= row.height / 2, "the last row is at \(row) under a \(header) header")
		#expect(page.underLastRow > Spacing.s5)
	}

	@Test func rowsWithRoomToSpareStillDontScroll() async throws {
		let workspace = await workspace(), toasts = ToastCenter.held()
		toasts.show("Deleted the transaction", icon: .deleted) {}
		let model = RegisterModel(workspace: workspace, scope: .account(accountId: "brokerage"))
		await model.load()
		let content = CGFloat(model.total) * RegisterTable.rowHeight
		let page = try await open(RegisterTable(model: model, open: { _ in }, delete: { _ in }), size: CGSize(width: 674, height: content + 200), toasts: toasts, rows: model.total)
		defer { page.window.close() }
		try await settle(page.window, "the table takes the room") { page.scroll.contentInsets.bottom > 0 }
		let top = page.scroll.contentView.bounds.minY
		page.scrollToEnd()
		#expect(page.scroll.contentView.bounds.minY == top)
	}
}
