import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
import VeritasTestSupport
@testable import VeritasMacUI

/// A register at 1280 with the sidebar open shows every amount in full, on the
/// first layout and after the window is widened and narrowed again. The
/// sidebar sits beside the page on macOS 27.0.1 and under it on 27.3, so each
/// register is laid out both ways: the whole window, and the page alone at
/// the width a sidebar beside it leaves.
@MainActor
@Suite(.serialized)
struct RegisterAmountFitTests {
	enum Sidebar: String, CaseIterable {
		case under, beside
	}

	private final class FixedSizeWindow: NSWindow {
		override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
	}

	nonisolated static let registers: [Destination] = [.combined(.onBudget), .combined(.all), .combined(.offBudget), .account(id: "checking")]

	@Test(arguments: registers, Sidebar.allCases)
	func everyAmountShowsInFullAt1280(destination: Destination, sidebar: Sidebar) async throws {
		let suite = TestDefaults.suite("veritas-register-amount-fit")
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }
		let besideWidth = Size.sidebar + 1
		func width(_ window: CGFloat) -> CGFloat { sidebar == .beside ? window - besideWidth : window }
		let window = await workspace(at: destination, pageOnly: sidebar == .beside, width: width(1280), defaults: defaults)
		defer { window.close() }

		let first = try await settledFit(in: window)
		#expect(first.problems.isEmpty, "\(destination), sidebar \(sidebar), first layout: \(first.problems)")
		#expect(first.rows > 0, "\(destination) shows rows")

		window.setContentSize(CGSize(width: width(1500), height: 800))
		_ = try await settledFit(in: window)
		window.setContentSize(CGSize(width: width(1280), height: 800))
		let again = try await settledFit(in: window)
		#expect(again.problems.isEmpty, "\(destination), sidebar \(sidebar), after a resize: \(again.problems)")
		if again.clip == first.clip {
			#expect(again.widths == first.widths, "the same room lays out the same: \(first.widths), then \(again.widths)")
		} else {
			// On macOS 27.0.1 the sidebar beside the page can settle at another width after a resize, leaving the register other room.
			let fresh = try await firstLayout(of: destination, withRoom: again.clip, defaults: defaults)
			#expect(fresh.widths == again.widths, "the same room lays out the same, whatever came before: \(fresh.widths) when opened with \(fresh.clip), \(again.widths) after a resize from \(first.clip) to \(again.clip)")
		}
	}

	@Test func aPageOpenedWithTheRoomAResizeLeftLaysOutAsTheResizedOne() async throws {
		let suite = TestDefaults.suite("veritas-register-amount-fit")
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }
		let destination = Destination.account(id: "checking")
		let window = await workspace(at: destination, pageOnly: true, width: 800, defaults: defaults)
		defer { window.close() }
		_ = try await settledFit(in: window)
		window.setContentSize(CGSize(width: 1500, height: 800))
		_ = try await settledFit(in: window)
		window.setContentSize(CGSize(width: 950, height: 800))
		let resized = try await settledFit(in: window)
		#expect(try #require(resized.widths["amount"]) < RegisterTable.Column.amount.width, "the figures gave Notes and Payee room: \(resized.widths)")
		let fresh = try await firstLayout(of: destination, withRoom: resized.clip, defaults: defaults)
		#expect(fresh.clip == resized.clip)
		#expect(fresh.widths == resized.widths, "\(fresh.widths), then \(resized.widths)")
	}

	/// The smallest window with its sidebar open, where a register has the least room.
	@Test(arguments: registers) func everyHeadingShowsInFullInTheSmallestWindowWithoutScrollingSideways(destination: Destination) async throws {
		let suite = TestDefaults.suite("veritas-register-amount-fit")
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }
		let window = await workspace(at: destination, pageOnly: true, width: WorkspaceWindow.minimumSize.width - Size.sidebar - 1, defaults: defaults)
		defer { window.close() }
		let fit = try await settledFit(in: window)
		#expect(fit.problems.isEmpty, "\(fit.problems)")
		let content = try #require(window.contentView)
		let table = try #require(Self.views(of: RegisterNSTable.self, in: content).first)
		for column in table.tableColumns where !column.isHidden {
			guard let kind = RegisterTable.Column(rawValue: column.identifier.rawValue), !kind.sharesWidth, kind != .cleared else { continue }
			#expect(column.width >= table.headingWidth(of: kind), "\(kind) is \(column.width) wide")
		}
		let room = try #require(table.enclosingScrollView).contentView.bounds.width
		#expect(table.frame.width <= room + 0.5, "the table is \(table.frame.width) wide in \(room)")
	}

	/// Rows that loaded before the table had a size have to be measured before it first draws,
	/// with no turn of the run loop in between for the columns to catch up in.
	@Test(arguments: [true, false])
	func theVeryFirstDrawFitsEveryDateAndFigure(isSmallest: Bool) async throws {
		let width = isSmallest ? WorkspaceWindow.minimumSize.width - Size.sidebar - 1 : 1200
		_ = NSApplication.shared
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let model = RegisterModel(workspace: workspace, scope: .account(accountId: "checking"))
		await model.load()
		let hosting = NSHostingView(rootView: RegisterTable(model: model, open: { _ in }, delete: { _ in }))
		hosting.frame = NSRect(x: 0, y: 0, width: width, height: 700)
		let window = FixedSizeWindow(contentRect: hosting.frame, styleMask: [.titled], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		defer { window.close() }
		window.contentView = hosting
		hosting.layoutSubtreeIfNeeded()

		let table = try #require(Self.views(of: RegisterNSTable.self, in: hosting).first)
		#expect(model.total > 0)
		for kind in [RegisterTable.Column.date, .amount, .balance] {
			let widest = (0..<min(model.total, 60)).compactMap { model.loadedRow(at: $0) }
				.map { RegisterCell.width(of: RegisterCell.text(of: $0, in: kind, model: model), in: kind) }.max() ?? 0
			let column = try column(kind, of: table)
			#expect(column.width >= widest, "\(kind) is \(column.width) wide for text \(widest) wide")
		}
	}

	@Test func textColumnsShareTheRoomInProportionDownToTheirMinimum() {
		#expect(RegisterNSTable.share(400, weights: [100, 300], minimums: [50, 50]) == [100, 300])
		#expect(RegisterNSTable.share(100, weights: [1, 2], minimums: [0, 0]) == [33, 67], "whole points, the spare one to the widest")
		#expect(RegisterNSTable.share(150, weights: [100, 300], minimums: [50, 50]) == [50, 100], "one held at its minimum leaves the rest to the other")
		#expect(RegisterNSTable.share(60, weights: [100, 300], minimums: [50, 50]) == [50, 50])
	}

	// MARK: A person resizing columns (Ryan: "Resizable, never too narrow.")

	@Test func figuresGiveBackSpareRoomInProportionAndNoMore() {
		#expect(RegisterNSTable.giveBack(0, spare: [10, 40]) == [0, 0])
		#expect(RegisterNSTable.giveBack(25, spare: [10, 40]) == [5, 20])
		#expect(RegisterNSTable.giveBack(500, spare: [10, 40, 0]) == [10, 40, 0], "never more than the spare room")
	}

	/// A narrow register squeezes Notes and Payee before it leaves room unused beside
	/// the amounts, and still shows every amount in full.
	@Test func aNarrowRegisterGivesTheFiguresSpareRoomToTheText() async throws {
		let (window, table) = try await register(.account(accountId: "checking"))
		defer { window.close() }
		window.setContentSize(CGSize(width: 640, height: 700))
		let narrow = try await settledFit(in: window)
		#expect(narrow.problems.isEmpty, "\(narrow.problems)")
		for kind in [RegisterTable.Column.amount, .balance] {
			let width = try column(kind, of: table).width
			#expect(width < kind.width, "\(kind) gave back room: \(width)")
			#expect(width >= table.minimumWidth(of: kind), "\(kind) still fits its widest figure")
		}
		window.setContentSize(CGSize(width: 1300, height: 700))
		_ = try await settledFit(in: window)
		#expect(try column(.amount, of: table).width == RegisterTable.Column.amount.width, "with room to spare, the amounts take their usual width")
	}

	@Test func aFigureColumnDraggedWiderKeepsItsWidthThroughAWindowResize() async throws {
		let (window, table) = try await register(.account(accountId: "checking"))
		defer { window.close() }
		let before = try column(.amount, of: table).width
		await drag(.amount, by: 60, in: table, window: window)
		let dragged = try column(.amount, of: table).width
		#expect(abs(dragged - (before + 60)) <= 2, "Amount went from \(before) to \(dragged)")

		window.setContentSize(CGSize(width: 1300, height: 700))
		_ = try await settledFit(in: window)
		window.setContentSize(CGSize(width: 1000, height: 700))
		let after = try await settledFit(in: window)
		#expect(try column(.amount, of: table).width == dragged, "the width a person chose survives the window resizing")
		#expect(after.problems.isEmpty, "\(after.problems)")
	}

	/// Only a width a person changed is theirs to keep: a click that only sorts, or a
	/// drag of one column, doesn't turn the others' fitted widths into choices.
	@Test func onlyTheColumnADragChangedBecomesAChosenWidth() async throws {
		let (window, table) = try await register(.account(accountId: "checking"))
		defer { window.close() }
		table.columnDragEnded(changedFrom: table.columnWidths)
		#expect(table.chosen.isEmpty, "nothing changed, so nothing is chosen")
		await drag(.amount, by: 40, in: table, window: window)
		#expect(Array(table.chosen.keys) == [.amount], "only Amount was dragged: \(table.chosen)")
	}

	@Test func draggingAFigureColumnNarrowerStopsAtItsWidestFigure() async throws {
		let (window, table) = try await register(.account(accountId: "checking"))
		defer { window.close() }
		window.setContentSize(CGSize(width: 1300, height: 700))
		_ = try await settledFit(in: window)
		let before = try column(.amount, of: table).width
		let floor = table.minimumWidth(of: .amount)
		try #require(floor < before - 10, "the widest figure, \(floor), leaves room to narrow from \(before)")
		await drag(.amount, by: -300, in: table, window: window)
		#expect(try column(.amount, of: table).width == floor, "the drag stops at the widest figure")
		let fit = try await settledFit(in: window)
		#expect(fit.problems.isEmpty, "\(fit.problems)")
	}

	@Test func aBigPayeeDragLeavesTheAmountsInView() async throws {
		let (window, table) = try await register(.onBudget)
		defer { window.close() }
		await drag(.payee, by: 900, in: table, window: window)
		let fit = try await settledFit(in: window)
		#expect(fit.problems.isEmpty, "\(fit.problems)")
		let clip = try #require(table.enclosingScrollView?.contentView)
		#expect(table.frame.width <= clip.bounds.width + 0.5, "the text columns gave the room back: the table is \(table.frame.width) in \(clip.bounds.width)")
	}

	/// A very wide drag widens the table past its clip view, which fits the columns
	/// again while the divider is still held. The drag still lands, held to the room
	/// that keeps every figure whole. The text columns still split the room in proportion,
	/// so only a drag far past the window takes the others all the way to their minimums.
	@Test func aPayeeDragWiderThanTheWindowStopsWhereTheFiguresStillFit() async throws {
		let (window, table) = try await register(.onBudget)
		defer { window.close() }
		let payee = try column(.payee, of: table)
		let start = payee.width
		let before = table.columnDragBegan()
		payee.width += 20_000
		table.fitColumns()
		window.layoutIfNeeded()
		table.columnDragEnded(changedFrom: before)
		let fit = try await settledFit(in: window)
		#expect(fit.problems.isEmpty, "\(fit.problems)")
		#expect(payee.width > start + 100, "Payee took the room the drag asked for, from \(start) to \(payee.width)")
		let others = table.tableColumns.filter { !$0.isHidden && $0 !== payee && RegisterTable.Column(rawValue: $0.identifier.rawValue)?.sharesWidth == true }
		#expect(others.allSatisfy { $0.width == $0.minWidth }, "the other text columns gave all they could: \(others.map { ($0.identifier.rawValue, $0.width, $0.minWidth) })")
		let clip = try #require(table.enclosingScrollView?.contentView)
		#expect(table.frame.width <= clip.bounds.width + 0.5, "the table is \(table.frame.width) in \(clip.bounds.width)")
	}

	/// A page of rows can land while the mouse is down in the header, as when a person
	/// sorts a register that is still loading. Its wider figure gets its room once they
	/// let go, even though the press changed no width.
	@Test func aWiderFigureThatArrivesWhileTheHeaderIsPressedStillGetsItsRoom() async throws {
		let (window, table) = try await register(.onBudget)
		defer { window.close() }
		let amount = try column(.amount, of: table)
		let wider = amount.width + 40
		try #require(wider <= amount.maxWidth)
		let before = table.columnDragBegan()
		table.needs([.amount: wider])
		table.columnDragEnded(changedFrom: before)
		window.layoutIfNeeded()
		try await Task.sleep(for: .milliseconds(100))
		#expect(amount.width >= wider, "the Amount column is \(amount.width) for a figure \(wider) wide")
	}

	// MARK: Remembered per register (Ryan: "Remember per register.")

	@Test func widthsComeBackWhenThePersonReturnsToARegisterAndNoOtherRegisterTakesThem() async throws {
		let settings = InMemoryBudgetSettings()
		let (window, table) = try await register(.account(accountId: "checking"), settings: settings)
		await drag(.amount, by: 60, in: table, window: window)
		await drag(.payee, by: 120, in: table, window: window)
		let dragged = try await settledFit(in: window).widths
		window.close()

		let (elsewhere, other) = try await register(.onBudget, settings: settings)
		#expect(other.chosen.isEmpty && other.chosenShares.isEmpty, "On budget keeps its own widths: \(other.chosen), \(other.chosenShares)")
		elsewhere.close()

		let (back, again) = try await register(.account(accountId: "checking"), settings: settings)
		defer { back.close() }
		#expect(try await settledFit(in: back).widths == dragged)
		#expect(again.chosen.keys.contains(.amount))
	}

	@Test func widthsSurviveARelaunch() async throws {
		let suite = TestDefaults.suite("veritas-register-widths")
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }
		let (window, table) = try await register(.all, settings: BookmarkedBudgetSettings(defaults: defaults))
		await drag(.date, by: 30, in: table, window: window)
		await drag(.notes, by: -80, in: table, window: window)
		let dragged = try await settledFit(in: window).widths
		window.close()

		let (relaunched, _) = try await register(.all, settings: BookmarkedBudgetSettings(defaults: defaults))
		defer { relaunched.close() }
		#expect(try await settledFit(in: relaunched).widths == dragged)
	}

	@Test func anotherBudgetsWidthsStayWithIt() async throws {
		let settings = InMemoryBudgetSettings()
		let cabin = URL(filePath: "/Users/Shared/Budgets/Cabin.veritas")
		settings.setRegisterColumnWidths(RegisterColumnWidths(fixed: ["amount": 400], shares: ["payee": 900]), for: cabin, register: "account:checking")
		let (window, table) = try await register(.account(accountId: "checking"), settings: settings)
		defer { window.close() }
		#expect(table.chosen.isEmpty && table.chosenShares.isEmpty)
		await drag(.amount, by: 50, in: table, window: window)
		#expect(settings.registerColumnWidths(for: cabin, register: "account:checking").fixed == ["amount": 400], "the other budget's widths are untouched")
		#expect(settings.registerColumnWidths(for: StubLaunch.budgetDocument, register: "account:checking").fixed.keys.contains("amount"))
	}

	@Test func aSavedFigureWidthNarrowerThanTheWidestFigureIsRaised() async throws {
		let settings = InMemoryBudgetSettings()
		settings.setRegisterColumnWidths(RegisterColumnWidths(fixed: ["amount": 20, "balance": 20]), for: StubLaunch.budgetDocument, register: "account:checking")
		let (window, table) = try await register(.account(accountId: "checking"), settings: settings)
		defer { window.close() }
		let fit = try await settledFit(in: window)
		#expect(fit.problems.isEmpty, "\(fit.problems)")
		#expect(try column(.amount, of: table).width == table.minimumWidth(of: .amount))
		#expect(try column(.balance, of: table).width == table.minimumWidth(of: .balance))
		#expect(table.minimumWidth(of: .amount) > 20)
	}

	/// Header reordering is on, and a column dragged to a new place changes no width.
	@Test func movingAColumnMarksNothingChosenAndSavesNothing() async throws {
		let settings = InMemoryBudgetSettings()
		let (window, table) = try await register(.account(accountId: "checking"), settings: settings)
		defer { window.close() }
		#expect(table.allowsColumnReordering)
		let before = table.columnWidths
		let order = table.tableColumns.map(\.identifier)
		let date = table.column(withIdentifier: NSUserInterfaceItemIdentifier(RegisterTable.Column.date.rawValue))
		let payee = table.column(withIdentifier: NSUserInterfaceItemIdentifier(RegisterTable.Column.payee.rawValue))
		table.moveColumn(date, toColumn: payee)
		#expect(table.tableColumns.map(\.identifier) != order, "Date now sits past Payee")
		#expect(table.columnWidths == before, "so the header has no drag to report")
		table.columnDragEnded(changedFrom: before)
		#expect(table.chosen.isEmpty && table.chosenShares.isEmpty, "\(table.chosen), \(table.chosenShares)")
		#expect(settings.registerColumnWidths(for: StubLaunch.budgetDocument, register: "account:checking").isEmpty)
	}

	@Test func aSortClickSavesNothing() async throws {
		let settings = InMemoryBudgetSettings()
		let (window, table) = try await register(.account(accountId: "checking"), settings: settings)
		defer { window.close() }
		table.sortDescriptors = [NSSortDescriptor(key: "amount", ascending: true)]
		_ = try await settledFit(in: window)
		#expect(table.chosen.isEmpty && table.chosenShares.isEmpty)
		#expect(settings.registerColumnWidths(for: StubLaunch.budgetDocument, register: "account:checking").isEmpty)
	}

	private func workspace(at destination: Destination, pageOnly: Bool, width: CGFloat, defaults: UserDefaults) async -> NSWindow {
		_ = NSApplication.shared
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), preferences: InMemoryDefaults())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		workspace.go(to: destination)
		let view = WorkspaceView(model: workspace, tour: GuidedTour(defaults: defaults))
		let hosting: NSViewController = pageOnly ? NSHostingController(rootView: view.page) : NSHostingController(rootView: view)
		let window = FixedSizeWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 800), styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
		window.animationBehavior = .none
		window.isReleasedWhenClosed = false
		window.alphaValue = 0
		window.ignoresMouseEvents = true
		window.contentViewController = hosting
		window.setContentSize(CGSize(width: width, height: 800))
		window.orderFront(nil)
		return window
	}

	/// The page alone, in a new window sized so the register has `room` across, as first laid out.
	private func firstLayout(of destination: Destination, withRoom room: CGFloat, defaults: UserDefaults) async throws -> Fit {
		var width = room
		var fit = Fit(problems: [], rows: 0, widths: [:])
		for _ in 0..<3 where fit.clip != room {
			let window = await workspace(at: destination, pageOnly: true, width: width, defaults: defaults)
			defer { window.close() }
			fit = try await settledFit(in: window)
			width += room - fit.clip
		}
		try #require(fit.clip == room, "no page width leaves the register \(room) across")
		return fit
	}

	private func register(_ scope: RegisterScope, settings: any LocalBudgetSettings = InMemoryBudgetSettings()) async throws -> (NSWindow, RegisterNSTable) {
		_ = NSApplication.shared
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: settings, format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let model = RegisterModel(workspace: workspace, scope: scope)
		await model.load()
		let hosting = NSHostingController(rootView: RegisterTable(model: model, open: { _ in }, delete: { _ in }))
		let window = FixedSizeWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
		window.animationBehavior = .none
		window.isReleasedWhenClosed = false
		window.alphaValue = 0
		window.ignoresMouseEvents = true
		window.contentViewController = hosting
		window.setContentSize(CGSize(width: 1000, height: 700))
		window.orderFront(nil)
		let fit = try await settledFit(in: window)
		try #require(fit.rows > 0 && fit.problems.isEmpty, "\(fit.problems)")
		let content = try #require(window.contentView)
		let table = try #require(Self.views(of: RegisterNSTable.self, in: content).first)
		return (window, table)
	}

	private func column(_ kind: RegisterTable.Column, of table: NSTableView) throws -> NSTableColumn {
		try #require(table.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(kind.rawValue)))
	}

	/// What a person's drag on a divider leaves behind. AppKit's header tracks the drag
	/// and sets the column's width, held to its minimum and maximum, then the table's
	/// header tells it the drag ended. Its tracking can't be driven offscreen: it
	/// doesn't take queued events in a test process that isn't the active app.
	private func drag(_ kind: RegisterTable.Column, by distance: CGFloat, in table: RegisterNSTable, window: NSWindow) async {
		guard let column = table.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(kind.rawValue)) else { return }
		#expect(table.headerView is RegisterHeaderView, "the header reports the end of a drag")
		let before = table.columnDragBegan()
		column.width += distance
		table.columnDragEnded(changedFrom: before)
		window.layoutIfNeeded()
		try? await Task.sleep(for: .milliseconds(100))
	}

	private struct Fit: Equatable {
		var problems: [String]
		var rows: Int
		var widths: [String: CGFloat]
		var clip: CGFloat = 0
	}

	private func settledFit(in window: NSWindow) async throws -> Fit {
		var last: Fit?
		var settled = 0
		for _ in 0..<300 where settled < 10 {
			try await Task.sleep(for: .milliseconds(20))
			window.layoutIfNeeded()
			let now = fit(in: window)
			settled = now == last && now.rows > 0 ? settled + 1 : 0
			last = now
		}
		return try #require(last)
	}

	private func fit(in window: NSWindow) -> Fit {
		guard let content = window.contentView, let table = Self.views(of: RegisterNSTable.self, in: content).first else {
			return Fit(problems: ["no register table"], rows: 0, widths: [:])
		}
		let column = table.column(withIdentifier: NSUserInterfaceItemIdentifier(RegisterTable.Column.amount.rawValue))
		let date = table.column(withIdentifier: NSUserInterfaceItemIdentifier(RegisterTable.Column.date.rawValue))
		let balance = table.column(withIdentifier: NSUserInterfaceItemIdentifier(RegisterTable.Column.balance.rawValue))
		guard column >= 0, !table.tableColumns[column].isHidden else {
			return Fit(problems: ["no Amount column"], rows: 0, widths: [:])
		}
		var problems: [String] = []
		let rect = table.rect(ofColumn: column)
		let visible = table.visibleRect
		if rect.maxX > visible.maxX + 0.5 {
			problems.append("the Amount column ends at \(Int(rect.maxX)), past the visible \(Int(visible.maxX)) of the table's \(Int(table.frame.width))")
		}
		let inWindow = table.convert(rect, to: nil)
		if inWindow.maxX > content.bounds.maxX + 0.5 {
			problems.append("the Amount column ends at \(Int(inWindow.maxX)) in a \(Int(content.bounds.width)) window")
		}
		let range = table.rows(in: visible)
		var rows = 0
		for row in range.location..<(range.location + range.length) {
			for other in [date, balance] where other >= 0 && !table.tableColumns[other].isHidden {
				guard let label = (table.view(atColumn: other, row: row, makeIfNecessary: true) as? RegisterCell)?.textField else { continue }
				let needs = label.cell?.cellSize.width ?? 0
				if !label.stringValue.isEmpty, needs > label.frame.width + 0.5 {
					problems.append("row \(row) \"\(label.stringValue)\" needs \(needs) and has \(label.frame.width)")
				}
			}
			guard let cell = table.view(atColumn: column, row: row, makeIfNecessary: true) as? RegisterCell,
			      let label = cell.textField, !label.stringValue.isEmpty else { continue }
			rows += 1
			let needs = label.cell?.cellSize.width ?? 0
			if needs > label.frame.width + 0.5 {
				problems.append("row \(row) \"\(label.stringValue)\" needs \(needs) and has \(label.frame.width)")
			}
		}
		let widths = Dictionary(uniqueKeysWithValues: table.tableColumns.filter { !$0.isHidden }.map { ($0.identifier.rawValue, $0.width) })
		return Fit(problems: problems, rows: rows, widths: widths, clip: table.enclosingScrollView?.contentView.bounds.width ?? 0)
	}

	private static func views<T: NSView>(of type: T.Type, in view: NSView) -> [T] {
		((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { views(of: type, in: $0) }
	}
}
