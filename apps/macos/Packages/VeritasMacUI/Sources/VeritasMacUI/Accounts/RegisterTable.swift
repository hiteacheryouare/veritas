import AppKit
import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// The register as an `NSTableView` (PLAN §6.7): SwiftUI lists can't scroll
/// 100k rows at display rate (R-PERF-3). Rows come a page at a time from
/// `RegisterModel`; a row not loaded yet draws empty until its page arrives.
struct RegisterTable: NSViewRepresentable {
	let model: RegisterModel
	var notes = RegisterNotesContext()
	/// A line under a row, in a register that has them: what the budget did with a card's row.
	var caption: ((RegisterRow) -> String?)?
	/// Files a typed row as the account's interest, where it keeps track of some.
	var markAsInterest: ((RegisterRow) -> Void)?
	let open: (RegisterRow) -> Void
	let delete: ([RegisterRow]) -> Void
	@Environment(\.focusRequest) private var focusRequest
	@Environment(\.toastRoom) fileprivate var toastRoom
	@AppStorage(DatePreferences.formatKey, store: AppPreferences.store) private var dateFormat = DatePreferences.Format.system

	func makeCoordinator() -> Coordinator { caption == nil ? Coordinator(self) : CaptionedCoordinator(self) }

	func makeNSView(context: Context) -> NSScrollView {
		let table = RegisterNSTable()
		table.coordinator = context.coordinator
		table.style = .inset
		table.usesAlternatingRowBackgroundColors = false
		table.rowHeight = Self.rowHeight
		table.intercellSpacing = NSSize(width: 12, height: 0)
		table.allowsMultipleSelection = true
		table.gridStyleMask = [.solidHorizontalGridLineMask]
		table.gridColor = ColorToken.separator.nsColor
		table.backgroundColor = ColorToken.surfaceField.nsColor
		table.setAccessibilityIdentifier("register.table")
		table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
		for column in Column.allCases {
			let tableColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(column.rawValue))
			tableColumn.title = column.title
			tableColumn.width = column.width
			tableColumn.minWidth = column == .cleared ? 24 : 50
			if column == .cleared { tableColumn.maxWidth = 28 }
			tableColumn.resizingMask = column.sharesWidth ? [.autoresizingMask, .userResizingMask] : .userResizingMask
			if let key = column.sortKey {
				tableColumn.sortDescriptorPrototype = NSSortDescriptor(key: key, ascending: column == .date ? false : true)
			}
			if column.isNumeric { tableColumn.headerCell.alignment = .right }
			table.addTableColumn(tableColumn)
		}
		table.dataSource = context.coordinator
		table.delegate = context.coordinator
		table.target = context.coordinator
		table.doubleAction = #selector(Coordinator.openClicked)
		table.menu = context.coordinator.menu
		table.headerView = RegisterHeaderView(frame: table.headerView?.frame ?? .zero)
		context.coordinator.table = table
		table.restore(model.columnWidths)
		model.rowsArrived = { [weak coordinator = context.coordinator] range in
			coordinator?.reload(range)
		}
		let scroll = NSScrollView()
		scroll.documentView = table
		scroll.hasVerticalScroller = true
		scroll.hasHorizontalScroller = true
		scroll.autohidesScrollers = true
		scroll.drawsBackground = false
		scroll.automaticallyAdjustsContentInsets = false
		scroll.contentView.postsFrameChangedNotifications = true
		scroll.contentView.postsBoundsChangedNotifications = true
		context.coordinator.scrollObserver = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: nil) { [weak coordinator = context.coordinator] _ in
			MainActor.assumeIsolated { coordinator?.placeFailure() }
		}
		context.coordinator.clipObserver = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: scroll.contentView, queue: nil) { [weak table, weak coordinator = context.coordinator] _ in
			MainActor.assumeIsolated {
				table?.fitColumns()
				coordinator?.leaveRoom()
				coordinator?.placeFailure()
			}
		}
		return scroll
	}

	static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
		for case let observer? in [coordinator.clipObserver, coordinator.scrollObserver] { NotificationCenter.default.removeObserver(observer) }
	}

	func updateNSView(_ scroll: NSScrollView, context: Context) {
		let coordinator = context.coordinator
		coordinator.parent = self
		guard let table = coordinator.table else { return }
		coordinator.leaveRoom()
		let shown: [Column: Bool] = [.balance: model.showsBalance, .account: model.accountID == nil]
		var columnsChanged = false
		for (column, isShown) in shown {
			guard let tableColumn = table.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(column.rawValue)), tableColumn.isHidden == isShown else { continue }
			tableColumn.isHidden = !isShown
			columnsChanged = true
		}
		if columnsChanged { table.fitColumns() }
		if coordinator.focusRequest != focusRequest {
			let isFirstPass = coordinator.focusRequest == nil
			coordinator.focusRequest = focusRequest
			if !isFirstPass {
				// Changing the first responder from inside updateNSView isn't allowed; defer it.
				Task { @MainActor in table.window?.makeFirstResponder(table) }
			}
		}
		let accent = AccentSelection.shared.choice
		let accentChanged = coordinator.accent != accent
		coordinator.accent = accent
		let tagsChanged = coordinator.tags != notes.tags
		coordinator.tags = notes.tags
		let dateFormatChanged = coordinator.dateFormat != dateFormat
		coordinator.dateFormat = dateFormat
		if coordinator.revision != model.revision || accentChanged || dateFormatChanged {
			coordinator.revision = model.revision
			coordinator.reloadAll()
		} else if tagsChanged {
			table.reloadData(forRowIndexes: IndexSet(integersIn: 0..<table.numberOfRows), columnIndexes: IndexSet(integer: Column.allCases.firstIndex(of: .notes) ?? 0))
		}
	}

	static let rowHeight: CGFloat = 32
	static let captionHeight: CGFloat = 16
	static let rowsOnATallScreen = 60

	enum Column: String, CaseIterable {
		case cleared, date, account, payee, envelope, notes, amount, balance

		var title: String {
			switch self {
			case .cleared: ""
			case .date: "Date"
			case .account: "Account"
			case .payee: "Payee"
			case .envelope: "Envelope"
			case .notes: "Notes"
			case .amount: "Amount"
			case .balance: "Balance"
			}
		}

		var width: CGFloat {
			switch self {
			case .cleared: 24
			case .date: 84
			case .account: 120
			case .payee: 260
			case .envelope: 150
			case .notes: 200
			case .amount, .balance: 100
			}
		}

		var sortKey: String? {
			switch self {
			case .date, .account, .payee, .notes, .amount: rawValue
			case .envelope: "category"
			case .cleared, .balance: nil
			}
		}

		var isNumeric: Bool { self == .amount || self == .balance }

		/// Text columns share the width the others leave and truncate their text. The rest
		/// keep the width a person gave them, and never go narrower than the widest text
		/// they've drawn, so a figure or a date never truncates.
		var sharesWidth: Bool {
			switch self {
			case .account, .payee, .envelope, .notes: true
			case .cleared, .date, .amount, .balance: false
			}
		}
	}

	@MainActor
	class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
		var parent: RegisterTable
		weak var table: RegisterNSTable?
		var revision = -1
		var accent = AccentSelection.shared.choice
		var tags = TagDirectory.empty
		var dateFormat = DatePreferences.Format.system
		var focusRequest: Int?
		var clipObserver: (any NSObjectProtocol)?
		var scrollObserver: (any NSObjectProtocol)?
		private var failureStrip: PageFailureStrip?
		let menu = NSMenu()
		private var rowElements: [Int: RegisterRowElement] = [:]
		private var labels: [String: String] = [:]

		init(_ parent: RegisterTable) {
			self.parent = parent
			super.init()
			menu.delegate = self
			menu.autoenablesItems = false
		}

		var model: RegisterModel { parent.model }

		/// A page arrived. It keeps the selection without scrolling to it, so
		/// a page loading in the background never moves the register.
		func reload(_ range: Range<Int>) {
			guard let table, !range.isEmpty else { return }
			let rows = IndexSet(integersIn: range.clamped(to: 0..<table.numberOfRows))
			table.reloadData(forRowIndexes: rows, columnIndexes: IndexSet(integersIn: 0..<table.numberOfColumns))
			labels = [:]
			measure(IndexSet(integersIn: range))
			restoreSelection(scrolling: false)
			placeFailure()
		}

		/// Lets the last row scroll clear of a toast, and never so far that a short table ends on no rows. The scroll bars
		/// keep their full length.
		func leaveRoom() {
			guard let scroll = table?.enclosingScrollView else { return }
			let rows = scroll.contentView.frame.height - scroll.contentView.contentInsets.top
			let lastRow = RegisterTable.rowHeight + (parent.caption == nil ? 0 : RegisterTable.captionHeight)
			let room = min(parent.toastRoom, max(rows - lastRow, 0))
			guard room != scroll.contentInsets.bottom else { return }
			scroll.contentInsets.bottom = room
			scroll.scrollerInsets.bottom = -room
		}

		/// Says a page couldn't be read where its first row on screen would be.
		func placeFailure() {
			guard let table, let scroll = table.enclosingScrollView else { return }
			let header = table.headerView.map { $0.convert($0.bounds, to: scroll).maxY } ?? 0
			var visible = scroll.contentView.frame
			visible.size.height -= max(header - visible.minY, 0)
			visible.origin.y = max(visible.minY, header)
			for (page, failure) in model.pageFailures.sorted(by: { $0.key < $1.key }) {
				let rows = model.rows(on: page)
				guard !rows.isEmpty, rows.upperBound <= table.numberOfRows else { continue }
				let gap = scroll.contentView.convert(table.rect(ofRow: rows.lowerBound).union(table.rect(ofRow: rows.upperBound - 1)), to: scroll)
				guard !gap.intersection(visible).isEmpty else { continue }
				let strip = failureStrip ?? PageFailureStrip()
				failureStrip = strip
				strip.show(failure, over: gap, within: visible) { [model] in await model.retryPages() }
				if strip.superview == nil { scroll.addSubview(strip, positioned: .above, relativeTo: scroll.contentView) }
				return
			}
			failureStrip?.removeFromSuperview()
			failureStrip = nil
		}

		/// Widens the date and figure columns to the widest text in `rows`.
		func measure(_ rows: IndexSet) {
			guard let table else { return }
			var widest: [Column: CGFloat] = [:]
			for index in rows {
				guard let row = model.loadedRow(at: index) else { continue }
				for column in [Column.date, .amount, .balance] {
					widest[column] = max(widest[column] ?? 0, RegisterCell.width(of: RegisterCell.text(of: row, in: column, model: model), in: column))
				}
			}
			table.needs(widest)
		}

		/// Scrolls only when the selected row moved, as after an edit that
		/// changes its date, so a reload from elsewhere leaves the view still.
		func reloadAll() {
			let before = table?.selectedRowIndexes.first
			rowElements = [:]
			labels = [:]
			table?.reloadData()
			if let table {
				// A table that hasn't been laid out yet shows no rows, and its first draw needs their widths.
				let visible = table.rows(in: table.visibleRect)
				let end = visible.location + max(visible.length, RegisterTable.rowsOnATallScreen)
				measure(IndexSet(integersIn: visible.location..<max(visible.location, min(end, model.total))))
			}
			let after = model.selection.compactMap { model.index(of: $0) }.min()
			restoreSelection(scrolling: after != before)
			placeFailure()
		}

		func restoreSelection(scrolling: Bool) {
			guard let table else { return }
			let rows = IndexSet(model.selection.compactMap { model.index(of: $0) })
			if rows != table.selectedRowIndexes { table.selectRowIndexes(rows, byExtendingSelection: false) }
			if scrolling, let first = rows.first { table.scrollRowToVisible(first) }
		}

		func accessibilityRow(_ index: Int, of table: RegisterNSTable) -> RegisterRowElement {
			if let element = rowElements[index] { return element }
			let element = RegisterRowElement(table: table, index: index)
			rowElements[index] = element
			return element
		}

		/// What VoiceOver reads for a row, built once per row until the rows reload.
		func accessibilityLabel(of row: RegisterRow) -> String {
			if let label = labels[row.id] { return label }
			let status = row.reconciled ? "Reconciled" : (row.cleared ? "Cleared" : "Uncleared")
			let parts = [
				row.shortDate(thisYear: model.thisYear),
				model.accountID == nil ? row.accountName : nil,
				PayeeText(row).label,
				row.envelopeText,
				row.isUnconfirmedEstimate ? InterestWords.spokenEstimate : nil,
				row.notes,
				(row.amount > 0 ? "+" : "") + model.format.amount(row.amount),
				model.showsBalance ? row.runningBalance.map { "balance \(model.format.amount($0))" } : nil,
				status,
				parent.caption?(row)
			]
			let label = parts.compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: ", ")
			labels[row.id] = label
			return label
		}

		func toggleCleared(_ row: RegisterRow) {
			guard !row.reconciled, !model.isReadOnly else { return }
			Task { await model.toggleCleared(row) }
		}

		func open(_ row: RegisterRow) {
			parent.open(row)
		}

		func numberOfRows(in tableView: NSTableView) -> Int { model.total }

		func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row index: Int) -> NSView? {
			guard let tableColumn, let column = Column(rawValue: tableColumn.identifier.rawValue) else { return nil }
			let cell = tableView.makeView(withIdentifier: tableColumn.identifier, owner: self) as? RegisterCell ?? RegisterCell(column: column)
			cell.lift = tableView.rect(ofRow: index).height - RegisterTable.rowHeight
			cell.show(model.row(at: index), column: column, model: model, notes: parent.notes) { [weak self] row in
				// A row drawn from before a reload waits for its fresh page.
				guard let self, self.model.loadedRow(at: index)?.id == row.id else { return }
				Task { await self.model.toggleCleared(row) }
			}
			if [.date, .amount, .balance].contains(column), let row = model.loadedRow(at: index) {
				self.table?.drew(RegisterCell.width(of: RegisterCell.text(of: row, in: column, model: model), in: column), in: column)
			}
			return cell
		}

		func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
			AccentRowView()
		}

		func tableViewSelectionDidChange(_ notification: Notification) {
			guard let table else { return }
			model.selection = Set(table.selectedRowIndexes.compactMap { model.loadedRow(at: $0)?.id })
			Task { await model.refreshMakeTransfer() }
		}

		func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
			guard let descriptor = tableView.sortDescriptors.first, let key = descriptor.key else { return }
			let sortKey: RegisterSortKey = switch key {
			case "account": .account
			case "payee": .payee
			case "category": .category
			case "notes": .notes
			case "amount": .amount
			default: .date
			}
			Task { await model.setSort(sortKey, ascending: descriptor.ascending) }
		}

		@objc func openClicked() {
			guard let table, table.clickedRow >= 0, let row = model.loadedRow(at: table.clickedRow) else { return }
			parent.open(row)
		}

		func openSelected() {
			guard let table, let first = table.selectedRowIndexes.first, let row = model.loadedRow(at: first) else { return }
			parent.open(row)
		}

		func deleteSelected() {
			let rows = model.selectedRows
			guard !rows.isEmpty, !model.isReadOnly else { return }
			parent.delete(rows)
		}

		func menuNeedsUpdate(_ menu: NSMenu) {
			menu.removeAllItems()
			guard let table, table.clickedRow >= 0, let row = model.loadedRow(at: table.clickedRow) else { return }
			if !table.selectedRowIndexes.contains(table.clickedRow) {
				table.selectRowIndexes([table.clickedRow], byExtendingSelection: false)
			}
			let rows = model.selectedRows
			let editable = !model.isReadOnly
			add("Edit…", enabled: editable && rows.count == 1) { [weak self] in self?.parent.open(row) }
			add("Duplicate", enabled: editable && rows.count == 1) { [weak self] in Task { await self?.model.duplicate(row.id) } }
			menu.addItem(.separator())
			if rows.count == 2, model.canMakeTransfer {
				add(VeritasCommands.markAsMoveMoney, enabled: editable) { [weak self] in Task { await self?.model.makeTransfer() } }
				menu.addItem(.separator())
			}
			let cleared = rows.allSatisfy(\.cleared)
			add(cleared ? "Mark Uncleared" : "Mark Cleared", enabled: editable && rows.contains { !$0.reconciled }) { [weak self] in
				Task { await self?.model.setCleared(rows.filter { !$0.reconciled }.map(\.id), !cleared) }
			}
			if let mark = parent.markAsInterest, rows.count == 1, row.canBeMarkedAsInterest {
				add(InterestWords.markAsInterest, enabled: editable) { mark(row) }
			}
			if row.reconciled {
				add("Unlock Reconciled", enabled: editable) { [weak self] in Task { await self?.model.unlock(row.id) } }
			}
			menu.addItem(.separator())
			add(rows.count == 1 ? "Delete Transaction" : "Delete \(rows.count) Transactions", enabled: editable) { [weak self] in self?.parent.delete(rows) }
		}

		private func add(_ title: String, enabled: Bool, _ action: @escaping () -> Void) {
			let item = ClosureMenuItem(title: title, action: action)
			item.isEnabled = enabled
			menu.addItem(item)
		}
	}

	/// Only a register with captions asks for row heights: a table that can answer is asked about
	/// every row at once, which a register of 100k rows can't afford.
	@MainActor
	final class CaptionedCoordinator: Coordinator {
		override func reload(_ range: Range<Int>) {
			table?.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: range.clamped(to: 0..<(table?.numberOfRows ?? 0))))
			super.reload(range)
		}

		private func caption(at index: Int) -> String? {
			model.row(at: index).flatMap { parent.caption?($0) }
		}

		@objc func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
			caption(at: row) == nil ? RegisterTable.rowHeight : RegisterTable.rowHeight + RegisterTable.captionHeight
		}

		override func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
			caption(at: row).map(CaptionRowView.init) ?? AccentRowView()
		}
	}
}

/// Return opens the selected row and Delete removes it, as in Actual.
///
/// Accessibility reads one element per row from the rows already loaded.
/// AppKit's own rows build every cell of every row when they're read, so on
/// a long register each UI test lookup, and VoiceOver, waited seconds.
final class RegisterNSTable: NSTableView {
	weak var coordinator: RegisterTable.Coordinator?
	/// The widest text each date and figure column has drawn: its minimum width. It
	/// only grows, so a column doesn't jump about as pages arrive.
	private var needed: [RegisterTable.Column: CGFloat] = [:]
	/// How the text columns split their share: a person's drag, or their usual widths.
	private var weights: [RegisterTable.Column: CGFloat] {
		Dictionary(uniqueKeysWithValues: RegisterTable.Column.allCases.filter(\.sharesWidth).map { ($0, chosenShares[$0] ?? $0.width) })
	}
	/// The widths a person dragged the date and figure columns to.
	private(set) var chosen: [RegisterTable.Column: CGFloat] = [:]
	/// How a person's drag left the text columns splitting their share.
	private(set) var chosenShares: [RegisterTable.Column: CGFloat] = [:]
	private var isFitting = false
	private var isTrackingDivider = false

	func needs(_ widths: [RegisterTable.Column: CGFloat]) {
		var grew = false
		for (column, width) in widths where width > (needed[column] ?? 0) {
			needed[column] = width
			grew = true
		}
		if grew { fitColumns() }
	}

	/// A cell is being drawn wider than its column has room for. The table is laying
	/// out, so the columns fit again just after.
	func drew(_ width: CGFloat, in column: RegisterTable.Column) {
		guard width > (needed[column] ?? 0) else { return }
		needed[column] = width
		Task { @MainActor [weak self] in self?.fitColumns() }
	}

	/// AppKit shares a new width out evenly; the columns then fit again in proportion, so a
	/// window resized and resized back lays out as it first did.
	override func resize(withOldSuperviewSize oldSize: NSSize) {
		isFitting = true
		super.resize(withOldSuperviewSize: oldSize)
		isFitting = false
		fitColumns()
	}

	/// A person pressed in the header. Until they let go, the columns aren't fitted
	/// again: a wide drag widens the table past its clip view, and fitting then would
	/// put back the widths the drag started from.
	func columnDragBegan() -> [NSUserInterfaceItemIdentifier: CGFloat] {
		isTrackingDivider = true
		return columnWidths
	}

	/// A person let go of a column divider. A date or figure column they resized keeps
	/// that width; the text columns split their share as they now stand, since AppKit
	/// gives and takes from them during a drag. Then the columns fit again, so a wide
	/// drag can't push the figures off the edge, and the register remembers the widths.
	func columnDragEnded(changedFrom before: [NSUserInterfaceItemIdentifier: CGFloat]) {
		isTrackingDivider = false
		guard columnWidths != before else {
			fitColumns()
			return
		}
		var changed = false
		var textChanged = false
		for column in tableColumns where !column.isHidden && column.width != before[column.identifier] {
			guard let kind = RegisterTable.Column(rawValue: column.identifier.rawValue) else { continue }
			changed = true
			if kind.sharesWidth { textChanged = true } else { chosen[kind] = column.width }
		}
		if textChanged {
			for column in tableColumns where !column.isHidden {
				if let kind = RegisterTable.Column(rawValue: column.identifier.rawValue), kind.sharesWidth { chosenShares[kind] = column.width }
			}
		}
		fitColumns()
		if changed {
			coordinator?.model.columnWidths = RegisterColumnWidths(
				fixed: Dictionary(uniqueKeysWithValues: chosen.map { ($0.key.rawValue, Double($0.value)) }),
				shares: Dictionary(uniqueKeysWithValues: chosenShares.map { ($0.key.rawValue, Double($0.value)) })
			)
		}
	}

	/// Shows a register's saved widths. A saved figure width narrower than today's
	/// widest figure is raised when the columns fit, never truncated.
	func restore(_ saved: RegisterColumnWidths) {
		func columns(_ widths: [String: Double], sharing: Bool) -> [RegisterTable.Column: CGFloat] {
			Dictionary(uniqueKeysWithValues: widths.compactMap { key, width in
				RegisterTable.Column(rawValue: key).flatMap { $0.sharesWidth == sharing && width > 0 ? ($0, CGFloat(width)) : nil }
			})
		}
		chosen = columns(saved.fixed, sharing: false)
		chosenShares = columns(saved.shares, sharing: true)
		fitColumns()
	}

	/// Each column's width, by its identifier, so a column dragged to a new place isn't taken for one resized.
	var columnWidths: [NSUserInterfaceItemIdentifier: CGFloat] {
		Dictionary(uniqueKeysWithValues: tableColumns.map { ($0.identifier, $0.width) })
	}

	/// A heading in full, with its sort arrow.
	func headingWidth(of kind: RegisterTable.Column) -> CGFloat {
		guard let heading = tableColumns.first(where: { $0.identifier.rawValue == kind.rawValue })?.headerCell else { return 0 }
		let arrow = kind.sortKey == nil ? 0 : heading.sortIndicatorRect(forBounds: NSRect(x: 0, y: 0, width: 100, height: 28)).width
		return ceil(heading.cellSize.width + arrow) + Spacing.s1
	}

	func minimumWidth(of kind: RegisterTable.Column) -> CGFloat {
		if kind == .cleared { return 24 }
		if kind == .envelope { return 100 }
		return max(needed[kind].map(ceil) ?? 50, headingWidth(of: kind))
	}

	/// Dates and figures take the width a person gave them or their usual width, never
	/// less than their text or their heading needs; the text columns share what's left of the visible
	/// width by their weights, down to their minimum. When that leaves the text columns
	/// less than their usual widths, the figures a person hasn't sized give back their
	/// spare room first. Past that the table scrolls sideways.
	func fitColumns() {
		guard !isFitting, !isTrackingDivider, let clip = enclosingScrollView?.contentView, clip.bounds.width > 0 else { return }
		let shown = tableColumns.compactMap { column in
			RegisterTable.Column(rawValue: column.identifier.rawValue).flatMap { column.isHidden ? nil : (column, $0) }
		}
		guard let first = shown.first, let last = shown.last else { return }
		isFitting = true
		defer { isFitting = false }
		for (column, kind) in shown where !kind.sharesWidth {
			let minimum = minimumWidth(of: kind)
			let width = min(max(chosen[kind] ?? kind.width, minimum), column.maxWidth)
			column.minWidth = min(column.minWidth, minimum)
			column.width = width
			column.minWidth = minimum
		}
		let inset = rect(ofColumn: column(withIdentifier: first.0.identifier)).minX
		let content = rect(ofColumn: column(withIdentifier: last.0.identifier)).maxX + inset
		let chrome = content - shown.reduce(0) { $0 + $1.0.width }
		let sharing = shown.filter(\.1.sharesWidth).map { (column: $0.0, weight: weights[$0.1] ?? $0.1.width) }
		let giving = shown.filter { !$0.1.sharesWidth && chosen[$0.1] == nil }.map(\.0)
		let shortfall = sharing.reduce(0) { $0 + $1.weight } - (clip.bounds.width - chrome - shown.filter { !$0.1.sharesWidth }.reduce(0) { $0 + $1.0.width })
		let given = Self.giveBack(max(shortfall, 0), spare: giving.map { $0.width - $0.minWidth })
		for (column, width) in zip(giving, given) {
			column.width -= width
		}
		let fixed = shown.filter { !$0.1.sharesWidth }.reduce(0) { $0 + $1.0.width }
		let widths = Self.share(max(clip.bounds.width - chrome - fixed, 0), weights: sharing.map(\.weight), minimums: sharing.map(\.column.minWidth))
		for (entry, width) in zip(sharing, widths) {
			entry.column.width = width
		}
		enumerateAvailableRowViews { row, _ in
			if row is CaptionRowView { row.needsLayout = true }
		}
	}

	/// How much of `need` each column gives back, in whole points, in proportion to its
	/// spare room and never more than it has.
	static func giveBack(_ need: CGFloat, spare: [CGFloat]) -> [CGFloat] {
		let total = spare.reduce(0) { $0 + max($1, 0) }
		guard need > 0, total > 0 else { return spare.map { _ in 0 } }
		let share = min(need, total) / total
		return spare.map { floor(max($0, 0) * share) }
	}

	/// `room` split in proportion to `weights` in whole points, none below its
	/// minimum. A column held at its minimum leaves the rest to share what remains.
	static func share(_ room: CGFloat, weights: [CGFloat], minimums: [CGFloat]) -> [CGFloat] {
		var widths = minimums
		var open = Set(weights.indices)
		var left = room
		while !open.isEmpty {
			let total = open.reduce(0) { $0 + weights[$1] }
			let short = open.filter { total <= 0 || left * weights[$0] / total < minimums[$0] }
			if short.isEmpty {
				for index in open { widths[index] = floor(left * weights[index] / total) }
				if let widest = open.max(by: { widths[$0] < widths[$1] }) {
					widths[widest] += max(left - open.reduce(0) { $0 + widths[$1] }, 0)
				}
				break
			}
			for index in short { widths[index] = minimums[index] }
			left -= short.reduce(0) { $0 + minimums[$1] }
			open.subtract(short)
		}
		return widths
	}

	override func accessibilityRows() -> [any NSAccessibilityRow]? {
		guard let coordinator else { return nil }
		return (0..<coordinator.model.total).map { coordinator.accessibilityRow($0, of: self) }
	}

	override func accessibilityVisibleRows() -> [any NSAccessibilityRow]? {
		guard let coordinator else { return nil }
		let visible = rows(in: visibleRect)
		return (visible.location..<(visible.location + visible.length)).map { coordinator.accessibilityRow($0, of: self) }
	}

	override func accessibilitySelectedRows() -> [any NSAccessibilityRow]? {
		guard let coordinator else { return nil }
		return selectedRowIndexes.map { coordinator.accessibilityRow($0, of: self) }
	}

	override func accessibilityChildren() -> [Any]? {
		(accessibilityRows() ?? []) + (accessibilityColumns() ?? [])
	}

	/// Every row, made into an element only when a client reads it.
	private func lazyRows(then extra: [Any] = []) -> RegisterRowList {
		RegisterRowList(rows: coordinator?.model.total ?? 0, then: extra) { [weak self] index in
			// AppKit reads accessibility on the main thread.
			nonisolated(unsafe) var element: Any = NSNull()
			MainActor.assumeIsolated {
				if let self, let coordinator = self.coordinator { element = coordinator.accessibilityRow(index, of: self) }
			}
			return element
		}
	}

	/// Accessibility clients, UI tests and VoiceOver among them, read a table's
	/// rows through this attribute route, where AppKit answers with its own rows
	/// instead of asking `accessibilityRows()`.
	@available(macOS, deprecated: 10.10, message: "AppKit still reads a table's rows here")
	override func accessibilityAttributeValue(_ attribute: NSAccessibility.Attribute) -> Any? {
		guard Self.rowAttributes.contains(attribute) else {
			return super.accessibilityAttributeValue(attribute)
		}
		// AppKit calls this on the main thread; the value only passes back to it.
		nonisolated(unsafe) var value: Any?
		MainActor.assumeIsolated {
			value = switch attribute {
			case .rows: lazyRows()
			case .visibleRows: accessibilityVisibleRows()
			case .selectedRows: accessibilitySelectedRows()
			default: lazyRows(then: accessibilityColumns() ?? [])
			}
		}
		return value
	}

	/// A client that pages a long list reads it here, where AppKit would also
	/// answer with its own rows.
	@available(macOS, deprecated: 10.10, message: "AppKit still pages a table's rows here")
	override func accessibilityArrayAttributeCount(_ attribute: NSAccessibility.Attribute) -> Int {
		guard Self.rowAttributes.contains(attribute) else { return super.accessibilityArrayAttributeCount(attribute) }
		return (accessibilityAttributeValue(attribute) as? NSArray)?.count ?? 0
	}

	@available(macOS, deprecated: 10.10, message: "AppKit still pages a table's rows here")
	override func accessibilityArrayAttributeValues(_ attribute: NSAccessibility.Attribute, index: Int, maxCount: Int) -> [Any] {
		guard Self.rowAttributes.contains(attribute) else {
			return super.accessibilityArrayAttributeValues(attribute, index: index, maxCount: maxCount)
		}
		guard let all = accessibilityAttributeValue(attribute) as? NSArray, index >= 0 else { return [] }
		let count = max(0, min(all.count - index, maxCount))
		return (index..<(index + count)).map { all.object(at: $0) }
	}

	override func accessibilityIndex(ofChild child: Any) -> Int {
		(child as? RegisterRowElement)?.accessibilityIndex() ?? super.accessibilityIndex(ofChild: child)
	}

	/// AppKit would answer with the cell's own text field or button, which sits
	/// outside the elements this table lists and can't find its parent.
	override func accessibilityHitTest(_ point: NSPoint) -> Any? {
		// AppKit calls this on the main thread; the element only passes back to it.
		nonisolated(unsafe) var hit: Any?
		MainActor.assumeIsolated {
			hit = element(atScreenPoint: point) ?? super.accessibilityHitTest(point)
		}
		return hit
	}

	private func element(atScreenPoint point: NSPoint) -> Any? {
		guard let window, let coordinator else { return nil }
		let local = convert(window.convertFromScreen(NSRect(origin: point, size: .zero)).origin, from: nil)
		guard visibleRect.contains(local) else { return nil }
		let index = row(at: local)
		guard index >= 0 else { return nil }
		let element = coordinator.accessibilityRow(index, of: self)
		let column = column(at: local)
		guard column >= 0, let kind = RegisterTable.Column(rawValue: tableColumns[column].identifier.rawValue) else { return element }
		return element.element(in: kind)
	}

	private nonisolated static let rowAttributes: [NSAccessibility.Attribute] = [.rows, .visibleRows, .selectedRows, .children]

	func screenFrame(_ rect: NSRect) -> NSRect {
		guard let window else { return .zero }
		return window.convertToScreen(convert(rect, to: nil))
	}

	override func mouseDown(with event: NSEvent) {
		let point = convert(event.locationInWindow, from: nil)
		let index = row(at: point)
		let column = column(at: point)
		if index >= 0, column >= 0, let cell = view(atColumn: column, row: index, makeIfNecessary: false) as? RegisterCell,
		   cell.takesClearedClick(at: cell.convert(point, from: self)) {
			cell.trackClearedPress()
			return
		}
		super.mouseDown(with: event)
	}

	override func keyDown(with event: NSEvent) {
		switch event.keyCode {
		case 36, 76: coordinator?.openSelected()
		case 51, 117: if !event.isARepeat { coordinator?.deleteSelected() }
		default: super.keyDown(with: event)
		}
	}
}

final class ClosureMenuItem: NSMenuItem {
	private let run: () -> Void

	init(title: String, action: @escaping () -> Void) {
		run = action
		super.init(title: title, action: #selector(fire), keyEquivalent: "")
		target = self
	}

	required init(coder: NSCoder) {
		run = {}
		super.init(coder: coder)
	}

	@objc private func fire() { run() }
}

/// Tells the table when a person lets go of a column divider. A click that only
/// sorts, or a drag that only moves a column, changes no width, so it tells the table nothing.
final class RegisterHeaderView: NSTableHeaderView {
	override func mouseDown(with event: NSEvent) {
		guard let table = tableView as? RegisterNSTable else { return super.mouseDown(with: event) }
		let before = table.columnDragBegan()
		super.mouseDown(with: event)
		table.columnDragEnded(changedFrom: before)
	}
}

/// A cell's text, which is never the view a point lands on, so the table answers for it.
/// The accessibility server (`AXUIElementCopyElementAtPosition`) needs this,
/// though `NSWindow.accessibilityHitTest` in a unit test resolves without it.
final class RegisterLabel: NSTextField {
	override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The cleared glyph, which a point never lands on, so the table answers for it.
/// A control that a point lands on is answered with its own cell, which a
/// client can't map back to the table. The table tracks a press on its glyph.
final class RegisterClearedButton: NSButton {
	override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

final class RegisterCell: NSTableCellView {
	private let label = RegisterLabel(labelWithString: "")
	private let button = RegisterClearedButton()
	private var toggle: ((RegisterRow) -> Void)?
	private var row: RegisterRow?
	private let column: RegisterTable.Column
	private let mark = NoteMarkView(frame: .zero)
	private var notesContext = RegisterNotesContext()
	private var centers: [NSLayoutConstraint] = []
	/// The room a caption takes under the row's text.
	var lift: CGFloat = 0 {
		didSet { if lift != oldValue { centers.forEach { $0.constant = -lift / 2 } } }
	}

	init(column: RegisterTable.Column) {
		self.column = column
		super.init(frame: .zero)
		identifier = NSUserInterfaceItemIdentifier(column.rawValue)
		if column == .cleared {
			button.bezelStyle = .inline
			button.isBordered = false
			button.imagePosition = .imageOnly
			button.target = self
			button.action = #selector(clicked)
			button.translatesAutoresizingMaskIntoConstraints = false
			addSubview(button)
			centers = [button.centerYAnchor.constraint(equalTo: centerYAnchor)]
			NSLayoutConstraint.activate(centers + [button.centerXAnchor.constraint(equalTo: centerXAnchor)])
		} else {
			label.lineBreakMode = .byTruncatingTail
			label.maximumNumberOfLines = 1
			label.usesSingleLineMode = true
			label.cell?.wraps = false
			label.cell?.truncatesLastVisibleLine = true
			label.translatesAutoresizingMaskIntoConstraints = false
			label.alignment = column.isNumeric ? .right : .left
			addSubview(label)
			textField = label
			let trailing = column == .notes ? mark.leadingAnchor : trailingAnchor
			if column == .notes {
				mark.translatesAutoresizingMaskIntoConstraints = false
				addSubview(mark)
				centers = [mark.centerYAnchor.constraint(equalTo: centerYAnchor)]
				NSLayoutConstraint.activate([
					mark.trailingAnchor.constraint(equalTo: trailingAnchor),
					mark.widthAnchor.constraint(equalToConstant: 18),
					mark.heightAnchor.constraint(equalToConstant: 18)
				])
			}
			centers.append(label.centerYAnchor.constraint(equalTo: centerYAnchor))
			NSLayoutConstraint.activate(centers + [
				label.leadingAnchor.constraint(equalTo: leadingAnchor),
				label.trailingAnchor.constraint(equalTo: trailing)
			])
		}
	}

	/// Whether a click lands on an enabled cleared glyph, the only place its button took one.
	func takesClearedClick(at point: NSPoint) -> Bool {
		column == .cleared && row != nil && button.isEnabled && button.frame.contains(point)
	}

	/// The button never gets the click through a hit test, and `NSControl.mouseDown` hands a click
	/// it isn't under back up to the table, so the press is tracked here: it toggles on release
	/// over the glyph, and dragging off cancels it.
	func trackClearedPress() {
		guard let window else { return }
		var inside = true
		button.highlight(true)
		while let event = window.nextEvent(matching: [.leftMouseUp, .leftMouseDragged]) {
			inside = button.bounds.contains(button.convert(event.locationInWindow, from: nil))
			button.highlight(inside)
			if event.type == .leftMouseUp { break }
		}
		button.highlight(false)
		if inside { clicked() }
	}

	/// Right-clicking a tag's chip offers its color; anywhere else the row's own menu.
	override func menu(for event: NSEvent) -> NSMenu? {
		guard column == .notes, let row else { return super.menu(for: event) }
		let text = MainActor.assumeIsolated { RegisterNotesText.shown(row) }
		let x = convert(event.locationInWindow, from: nil).x - label.frame.minX
		let chips = MainActor.assumeIsolated { RegisterNotesText.chips(text, tags: notesContext.tags) }
		guard let chip = chips.first(where: { $0.span.contains(x) }) else { return super.menu(for: event) }
		let context = notesContext
		let current = context.tags.color(of: chip.name)
		let menu = NSMenu()
		menu.autoenablesItems = false
		let title = NSMenuItem(title: "#" + chip.name, action: nil, keyEquivalent: "")
		title.isEnabled = false
		menu.addItem(title)
		menu.addItem(.separator())
		let change = ClosureMenuItem(title: "Change Color…") { [weak self] in
			guard let self else { return }
			let rect = NSRect(x: self.label.frame.minX + chip.span.lowerBound, y: 0, width: chip.span.upperBound - chip.span.lowerBound, height: self.bounds.height)
			MainActor.assumeIsolated {
				if let color = context.tagColor(chip.name) { TagColorPopover.show(color, relativeTo: rect, of: self) }
			}
		}
		change.isEnabled = !context.isReadOnly
		menu.addItem(change)
		let reset = ClosureMenuItem(title: "Use Theme Color") { context.setTagColor(chip.name, nil) }
		reset.isEnabled = !context.isReadOnly && current != nil
		menu.addItem(reset)
		menu.addItem(.separator())
		menu.addItem(ClosureMenuItem(title: "Manage Tags…") { context.manageTags() })
		return menu
	}

	required init?(coder: NSCoder) { nil }

	@objc private func clicked() {
		if let row { toggle?(row) }
	}

	/// An attributed value sets its own paragraph style, so it would wrap past the label's truncation.
	static func oneLine(_ text: NSAttributedString) -> NSAttributedString {
		let line = NSMutableAttributedString(attributedString: text)
		let style = NSMutableParagraphStyle()
		style.lineBreakMode = .byTruncatingTail
		line.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: line.length))
		return line
	}

	private static let body = NSFont.systemFont(ofSize: TextSize.body.rawValue)
	private static let figures = NSFont.monospacedDigitSystemFont(ofSize: TextSize.body.rawValue, weight: .medium)
	private static let amountFont = NSFont.monospacedDigitSystemFont(ofSize: TextSize.body.rawValue, weight: .semibold)
	private static let direction = NSFont.systemFont(ofSize: TextSize.body.rawValue, weight: .semibold)
	private static let payee = NSFont.systemFont(ofSize: TextSize.body.rawValue, weight: .medium)
	private static let income = NSColor(Color(ColorToken.moneyIncome))
	private static let reconciled = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: "Reconciled")
	private static let cleared = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: "Cleared")
	private static let uncleared = NSImage(systemSymbolName: "circle", accessibilityDescription: "Uncleared")

	func show(_ row: RegisterRow?, column: RegisterTable.Column, model: RegisterModel, notes context: RegisterNotesContext, toggle: @escaping (RegisterRow) -> Void) {
		self.row = row
		self.toggle = toggle
		notesContext = context
		mark.isHidden = true
		let body = Self.body
		let figures = Self.figures
		label.textColor = ColorToken.textPrimary.nsColor
		label.font = body
		guard let row else {
			label.stringValue = ""
			button.image = nil
			return
		}
		switch column {
		case .cleared:
			button.image = row.reconciled ? Self.reconciled : (row.cleared ? Self.cleared : Self.uncleared)
			button.contentTintColor = row.cleared ? ColorToken.accent.nsColor : ColorToken.textTertiary.nsColor
			button.isEnabled = !row.reconciled && !model.isReadOnly
			button.setAccessibilityIdentifier("register.cleared.\(row.id)")
		case .date:
			label.stringValue = Self.text(of: row, in: .date, model: model)
			label.textColor = ColorToken.textSecondary.nsColor
			label.font = figures
		case .account:
			label.stringValue = row.accountName
			label.textColor = ColorToken.textSecondary.nsColor
		case .payee:
			let payee = PayeeText(row)
			let text = NSMutableAttributedString()
			if let direction = payee.direction {
				text.append(NSAttributedString(string: direction + " ", attributes: [.font: Self.direction, .foregroundColor: ColorToken.textSecondary.nsColor]))
			}
			text.append(NSAttributedString(string: payee.text, attributes: [.font: Self.payee, .foregroundColor: ColorToken.textPrimary.nsColor]))
			label.attributedStringValue = Self.oneLine(text)
		case .envelope:
			label.stringValue = row.envelopeText
			label.textColor = row.amount > 0 && !row.isTransfer ? Self.income : ColorToken.textSecondary.nsColor
		case .notes:
			let text = row.notes ?? ""
			MainActor.assumeIsolated {
				let shown = RegisterNotesText.shown(row)
				label.attributedStringValue = Self.oneLine(RegisterNotesText.attributed(shown, tags: context.tags))
				label.setAccessibilityLabel(shown)
			}
			mark.isHidden = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
			mark.note = text
			mark.tags = context.tags
			mark.setTagColor = context.isReadOnly ? nil : context.setTagColor
			mark.clicked = { [weak self] in
				guard let self, let row = self.row else { return }
				self.notesContext.edit(row)
			}
		case .amount:
			label.stringValue = Self.text(of: row, in: .amount, model: model)
			label.font = Self.amountFont
			label.textColor = row.amount > 0 && !row.isTransfer ? Self.income : ColorToken.textPrimary.nsColor
		case .balance:
			label.stringValue = Self.text(of: row, in: .balance, model: model)
			label.textColor = ColorToken.textSecondary.nsColor
			label.font = figures
		}
	}

	/// What a date or figure cell shows.
	static func text(of row: RegisterRow, in column: RegisterTable.Column, model: RegisterModel) -> String {
		switch column {
		case .date: row.shortDate(thisYear: model.thisYear)
		case .amount: (row.amount > 0 ? "+" : "") + model.format.amount(row.amount)
		case .balance: row.runningBalance.map { model.format.amount($0) } ?? ""
		default: ""
		}
	}

	private static let measuring = NSTextField(labelWithString: "")

	/// The width a date or figure cell needs to draw `text` whole.
	static func width(of text: String, in column: RegisterTable.Column) -> CGFloat {
		measuring.font = column == .amount ? amountFont : figures
		measuring.stringValue = text
		return measuring.cell?.cellSize.width ?? 0
	}
}

/// A selected row in the accent's soft tint, with its text left as it is, instead of the system accent's solid fill.
class AccentRowView: NSTableRowView {
	static var selectionColor: NSColor { ColorToken.accentSoft.nsColor }

	override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }

	override func drawSelection(in dirtyRect: NSRect) {
		Self.selectionColor.setFill()
		bounds.fill()
	}
}

/// A row with a line under it that starts at the payee and runs to the last column.
final class CaptionRowView: AccentRowView {
	private let label = RegisterLabel(labelWithString: "")

	init(_ caption: String) {
		super.init(frame: .zero)
		label.stringValue = caption
		label.font = NSFont.systemFont(ofSize: TextSize.caption.rawValue)
		label.textColor = ColorToken.textSecondary.nsColor
		label.lineBreakMode = .byTruncatingTail
		label.toolTip = caption
		// The row's own accessibility element reads it.
		label.setAccessibilityElement(false)
		addSubview(label)
	}

	required init?(coder: NSCoder) { nil }

	override func layout() {
		super.layout()
		guard let table = superview as? NSTableView, let last = table.tableColumns.lastIndex(where: { !$0.isHidden }) else { return }
		let payee = table.column(withIdentifier: NSUserInterfaceItemIdentifier(RegisterTable.Column.payee.rawValue))
		guard payee >= 0 else { return }
		let start = table.rect(ofColumn: payee).minX + Spacing.s1, height = label.intrinsicContentSize.height
		label.frame = NSRect(x: start, y: bounds.height - height - Spacing.s2, width: max(table.rect(ofColumn: last).maxX - start, 0), height: height)
	}
}
