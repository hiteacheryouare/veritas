import AppKit
import Observation
import SwiftUI
import Testing
import VeritasCore
import VeritasKit
@testable import VeritasMacUI

@Suite(.serialized)
@MainActor
struct CombinedRegisterTests {
	private func workspace() async -> WorkspaceModel {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(directory: StubLaunch.budgetDirectory)
		return workspace
	}

	private func host<V: View>(_ view: V, size: CGSize = CGSize(width: 1100, height: 700)) -> (NSView, NSWindow) {
		let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
		host.frame.size = size
		let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.contentView = host
		host.layoutSubtreeIfNeeded()
		RunLoop.main.run(until: .now.addingTimeInterval(0.3))
		return (host, window)
	}

	private static func views<T: NSView>(of type: T.Type, in view: NSView) -> [T] {
		(view as? T).map { [$0] } ?? [] + view.subviews.flatMap { views(of: type, in: $0) }
	}

	private func leg(_ workspace: WorkspaceModel, account: String, amount: Int64, payee: String, category: String? = nil) async -> String {
		let id = UUID().uuidString.lowercased()
		let draft = TransactionDraft(
			id: id, accountId: account, date: "2026-11-09", amount: amount, payeeId: nil, payeeName: payee,
			categoryId: category, notes: nil, cleared: false, splits: []
		)
		#expect(await workspace.perform(.addTransaction(transaction: draft)))
		return id
	}

	@Test func theTableShowsAnAccountColumnAndNoRunningBalanceInACombinedRegister() async throws {
		let workspace = await workspace()
		for (scope, isCombined) in [(RegisterScope.all, true), (.onBudget, true), (.account(accountId: "checking"), false)] {
			let model = RegisterModel(workspace: workspace, scope: scope)
			await model.load()
			let (view, window) = host(RegisterTable(model: model, open: { _ in }, delete: { _ in }))
			defer { window.close() }
			let table = try #require(Self.views(of: NSTableView.self, in: view).first)
			func column(_ id: String) -> NSTableColumn? { table.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(id)) }
			#expect(column("account")?.isHidden == !isCombined, "\(scope)")
			#expect(column("balance")?.isHidden == isCombined, "\(scope)")
		}
	}

	@Test func onBudgetAndOffBudgetListOnlyTheirOwnOpenAccounts() async throws {
		let workspace = await workspace()
		let on = RegisterModel(workspace: workspace, scope: .onBudget)
		let off = RegisterModel(workspace: workspace, scope: .offBudget)
		await on.load()
		await off.load()
		let onAccounts = Set(on.loadedRows.map(\.accountName))
		let offAccounts = Set(off.loadedRows.map(\.accountName))
		#expect(onAccounts.contains("Checking") && !onAccounts.contains("Brokerage"))
		#expect(offAccounts.contains("Brokerage") && !offAccounts.contains("Checking"))
		let all = RegisterModel(workspace: workspace, scope: .all)
		await all.load()
		#expect(all.total == on.total + off.total, "the stub's closed account holds no rows")
	}

	@Test func twoLegsInDifferentAccountsLinkFromAllAccounts() async throws {
		let workspace = await workspace()
		let out = await leg(workspace, account: "checking", amount: -4_000, payee: "Cash move")
		let into = await leg(workspace, account: "brokerage", amount: 4_000, payee: "Cash move")
		let register = RegisterModel(workspace: workspace, scope: .all)
		await register.load()
		register.selection = [out, into]
		await register.refreshMakeTransfer()
		#expect(register.canMakeTransfer)
		#expect(await register.makeTransfer())
		await register.load()
		let rows = Dictionary(uniqueKeysWithValues: register.loadedRows.map { ($0.id, $0) })
		#expect(rows[out]?.counterpartId == into && rows[into]?.counterpartId == out)
		#expect(rows[out].map(PayeeText.init)?.label == "→ To Brokerage")
		#expect(rows[into].map(PayeeText.init)?.label == "← From Checking")
		#expect(!register.canMakeTransfer, "a linked pair isn't offered again")
	}

	/// A UI test clicks an element at its activation point, so each row, and
	/// each cell in it, has to name a point inside its own row.
	@Test func everyRegisterElementActivatesInsideItsOwnRowOnceLegsAreAdded() async throws {
		let workspace = await workspace()
		let register = RegisterModel(workspace: workspace, scope: .all)
		await register.load()
		let (view, window) = host(RegisterTable(model: register, open: { _ in }, delete: { _ in }))
		defer { window.close() }
		let table = try #require(Self.views(of: RegisterNSTable.self, in: view).first)
		let out = await leg(workspace, account: "checking", amount: -4_000, payee: "Cash move")
		let into = await leg(workspace, account: "brokerage", amount: 4_000, payee: "Cash move")
		await register.load()
		let deadline = ContinuousClock.now + .seconds(5)
		while table.numberOfRows != register.total, ContinuousClock.now < deadline {
			try await Task.sleep(for: .milliseconds(20))
		}
		#expect(table.numberOfRows == register.total, "the table reloaded with both legs")

		func drawnRow(at point: NSPoint) -> Int {
			table.row(at: table.convert(window.convertPoint(fromScreen: point), from: nil))
		}
		let rows = try #require(table.accessibilityRows() as? [RegisterRowElement])
		let legs = try [out, into].map { try #require(register.index(of: $0)) }
		for index in Set(legs + Array(0..<4)) {
			let element = rows[index]
			let id = try #require(register.loadedRow(at: index)?.id)
			#expect(element.accessibilityIdentifier() == "register.row.\(id)")
			#expect(drawnRow(at: element.accessibilityActivationPoint()) == index, "row \(index) is clicked inside itself")
			for child in element.accessibilityChildren() ?? [] {
				let cell = try #require(child as? NSAccessibilityElement)
				#expect(drawnRow(at: cell.accessibilityActivationPoint()) == index, "\(cell.accessibilityRole()?.rawValue ?? "") in row \(index)")
			}
		}

		#expect(table.accessibilityArrayAttributeCount(.rows) == register.total)
		let paged = table.accessibilityArrayAttributeValues(.rows, index: legs[0], maxCount: 2)
		#expect(paged.map { ($0 as? RegisterRowElement)?.accessibilityIndex() } == [legs[0], legs[0] + 1], "a paged read lists the same rows")
		#expect(table.accessibilityIndex(ofChild: rows[legs[1]]) == legs[1])
	}

	/// A UI test's click asks the window what sits under the element first,
	/// and refuses an answer that isn't the element or inside it.
	@Test func theWindowsHitTestAnswersWithTheRegistersOwnElements() async throws {
		let workspace = await workspace()
		let register = RegisterModel(workspace: workspace, scope: .account(accountId: "checking"))
		await register.load()
		let (view, window) = host(RegisterTable(model: register, open: { _ in }, delete: { _ in }))
		defer { window.close() }
		let table = try #require(Self.views(of: RegisterNSTable.self, in: view).first)
		let rows = try #require(table.accessibilityRows() as? [RegisterRowElement])
		for index in 0..<3 {
			let row = rows[index]
			let children = try #require(row.accessibilityChildren() as? [NSAccessibilityElement])
			let payee = try #require(children.first { $0 is RegisterCellElement })
			let cleared = try #require(children.first { $0 is RegisterClearedElement })
			#expect(window.accessibilityHitTest(payee.accessibilityActivationPoint()) as AnyObject? === payee, "the payee in row \(index)")
			#expect(window.accessibilityHitTest(cleared.accessibilityActivationPoint()) as AnyObject? === cleared, "the cleared toggle in row \(index)")
			let frame = row.accessibilityFrame()
			let amount = NSPoint(x: frame.minX + frame.width * 0.9, y: frame.midY)
			#expect(window.accessibilityHitTest(amount) as AnyObject? === row, "elsewhere in row \(index)")
		}
	}

	/// IMP-12.2, as the core does it: a category goes when both accounts are on budget or both are off budget, and across the line only the off-budget row loses it.
	@Test func theStubsMakeTransferClearsCategoriesAsTheCoreDoes() async throws {
		let cases: [(String, String, [String?])] = [
			("checking", "savings", [nil, nil]),
			("checking", "brokerage", ["groceries", nil]),
			("brokerage", "checking", [nil, "groceries"]),
			("brokerage", "carloan", [nil, nil])
		]
		for (from, into, expected) in cases {
			let workspace = await workspace()
			let out = await leg(workspace, account: from, amount: -4_000, payee: "Move", category: "groceries")
			let received = await leg(workspace, account: into, amount: 4_000, payee: "Move", category: "groceries")
			let register = RegisterModel(workspace: workspace, scope: .all)
			await register.load()
			register.selection = [out, received]
			await register.refreshMakeTransfer()
			#expect(await register.makeTransfer(), "\(from) to \(into)")
			await register.load()
			let rows = Dictionary(uniqueKeysWithValues: register.loadedRows.map { ($0.id, $0) })
			#expect(rows[out]?.categoryId == expected[0], "\(from) to \(into): the withdrawal's category")
			#expect(rows[received]?.categoryId == expected[1], "\(from) to \(into): the deposit's category")
		}
	}

	@Test func theStubsHeaderFiguresAddUp() async throws {
		let workspace = await workspace()
		let register = RegisterModel(workspace: workspace, scope: .onBudget)
		await register.load()
		let totals = try #require(register.totals)
		#expect(totals.cleared + totals.uncleared == totals.balance)
		#expect(totals.filtered == nil)
		await register.setFilter { $0.search = "Fernwood" }
		let filtered = try #require(register.totals?.filtered)
		#expect(filtered != 0 && filtered != totals.balance)
		#expect(register.totals?.balance == totals.balance, "the scope's figures don't follow the filter")
	}

	@Test func theSidebarMarksTheCombinedRegisterOnScreen() async throws {
		let workspace = await workspace()
		let (view, window) = host(SidebarView(model: workspace), size: CGSize(width: 252, height: 900))
		defer { window.close() }
		let table = try #require(Self.views(of: NSTableView.self, in: view).first)
		let before = table.selectedRow
		workspace.go(to: .combined(.offBudget))
		try await Task.sleep(for: .milliseconds(300))
		#expect(table.numberOfSelectedRows == 1)
		#expect(table.selectedRow != before)
		workspace.go(to: .combined(.all))
		try await Task.sleep(for: .milliseconds(300))
		let all = table.selectedRow
		workspace.go(to: .combined(.onBudget))
		try await Task.sleep(for: .milliseconds(300))
		#expect(table.selectedRow == all + 1, "On budget sits right under All accounts")
	}
}

/// A window redraw builds a sheet again with a fresh model. The sheet keeps the one it opened with.
@Suite(.serialized)
@MainActor
struct SheetsKeepTheirModelTests {
	@Observable
	final class Offer {
		var transaction: TransactionEditorModel
		var move: MoveMoneyModel
		init(transaction: TransactionEditorModel, move: MoveMoneyModel) {
			self.transaction = transaction
			self.move = move
		}
	}

	private func host<V: View>(_ view: V) -> (NSView, NSWindow) {
		let host = NSHostingView(rootView: view)
		host.frame.size = CGSize(width: 700, height: 700)
		let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.contentView = host
		host.layoutSubtreeIfNeeded()
		RunLoop.main.run(until: .now.addingTimeInterval(0.3))
		return (host, window)
	}

	private func amountField(in view: NSView) -> FocusingTextField? {
		if let field = view as? FocusingTextField { return field }
		return view.subviews.lazy.compactMap(amountField(in:)).first
	}

	private func workspace() async -> WorkspaceModel {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(directory: StubLaunch.budgetDirectory)
		return workspace
	}

	@Test func theTransactionSheetKeepsWhatWasTypedWhenItsWindowRedraws() async throws {
		let workspace = await workspace()
		let offer = Offer(
			transaction: TransactionEditorModel(workspace: workspace, accountID: nil),
			move: MoveMoneyModel(workspace: workspace, fromID: "checking")
		)
		let first = offer.transaction
		let (view, window) = host(Redrawn(offer: offer, show: .transaction))
		defer { window.close() }
		first.typeAmount("12.34")
		try await Task.sleep(for: .milliseconds(200))
		offer.transaction = TransactionEditorModel(workspace: workspace, accountID: nil)
		try await Task.sleep(for: .milliseconds(300))
		view.layoutSubtreeIfNeeded()
		let field = try #require(amountField(in: view))
		#expect(field.stringValue == "12.34", "the sheet still shows the model it opened with")
	}

	@Test func moveMoneyKeepsWhatWasTypedWhenItsWindowRedraws() async throws {
		let workspace = await workspace()
		let offer = Offer(
			transaction: TransactionEditorModel(workspace: workspace, accountID: nil),
			move: MoveMoneyModel(workspace: workspace, fromID: "checking")
		)
		let first = offer.move
		let (view, window) = host(Redrawn(offer: offer, show: .move))
		defer { window.close() }
		first.typeAmount("56.78")
		try await Task.sleep(for: .milliseconds(200))
		offer.move = MoveMoneyModel(workspace: workspace, fromID: "checking")
		try await Task.sleep(for: .milliseconds(300))
		view.layoutSubtreeIfNeeded()
		let field = try #require(amountField(in: view))
		#expect(field.stringValue == "56.78", "the sheet still shows the model it opened with")
	}
}

private enum Shown { case transaction, move }

private struct Redrawn: View {
	let offer: SheetsKeepTheirModelTests.Offer
	let show: Shown

	var body: some View {
		switch show {
		case .transaction: TransactionSheet(model: offer.transaction)
		case .move: MoveMoneySheet(model: offer.move)
		}
	}
}
