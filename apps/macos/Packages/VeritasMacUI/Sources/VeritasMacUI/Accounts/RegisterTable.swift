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
	let open: (RegisterRow) -> Void
	let delete: ([RegisterRow]) -> Void
	@Environment(\.focusRequest) private var focusRequest
	@AppStorage(DatePreferences.formatKey, store: AppPreferences.store) private var dateFormat = DatePreferences.Format.system

	func makeCoordinator() -> Coordinator { Coordinator(self) }

	func makeNSView(context: Context) -> NSScrollView {
		let table = RegisterNSTable()
		table.coordinator = context.coordinator
		table.style = .inset
		table.usesAlternatingRowBackgroundColors = false
		table.rowHeight = 32
		table.intercellSpacing = NSSize(width: 12, height: 0)
		table.allowsMultipleSelection = true
		table.gridStyleMask = [.solidHorizontalGridLineMask]
		table.gridColor = ColorToken.separator.nsColor
		table.setAccessibilityIdentifier("register.table")
		for column in Column.allCases {
			let tableColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(column.rawValue))
			tableColumn.title = column.title
			tableColumn.width = column.width
			tableColumn.minWidth = column == .cleared ? 24 : 50
			if column == .cleared { tableColumn.maxWidth = 28 }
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
		context.coordinator.table = table
		model.rowsArrived = { [weak coordinator = context.coordinator] range in
			coordinator?.reload(range)
		}
		let scroll = NSScrollView()
		scroll.documentView = table
		scroll.hasVerticalScroller = true
		scroll.drawsBackground = false
		return scroll
	}

	func updateNSView(_ scroll: NSScrollView, context: Context) {
		let coordinator = context.coordinator
		coordinator.parent = self
		guard let table = coordinator.table else { return }
		table.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(Column.balance.rawValue))?.isHidden = !model.showsBalance
		table.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(Column.account.rawValue))?.isHidden = model.accountID != nil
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
			case .payee: 220
			case .envelope: 150
			case .notes: 260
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
	}

	@MainActor
	final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
		var parent: RegisterTable
		weak var table: NSTableView?
		var revision = -1
		var accent = AccentSelection.shared.choice
		var tags = TagDirectory.empty
		var dateFormat = DatePreferences.Format.system
		var focusRequest: Int?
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
			restoreSelection(scrolling: false)
		}

		/// Scrolls only when the selected row moved, as after an edit that
		/// changes its date, so a reload from elsewhere leaves the view still.
		func reloadAll() {
			let before = table?.selectedRowIndexes.first
			rowElements = [:]
			labels = [:]
			table?.reloadData()
			let after = model.selection.compactMap { model.index(of: $0) }.min()
			restoreSelection(scrolling: after != before)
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
				row.notes,
				(row.amount > 0 ? "+" : "") + model.format.amount(row.amount),
				model.showsBalance ? row.runningBalance.map { "balance \(model.format.amount($0))" } : nil,
				status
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
			cell.show(model.row(at: index), column: column, model: model, notes: parent.notes) { [weak self] row in
				// A row drawn from before a reload waits for its fresh page.
				guard let self, self.model.loadedRow(at: index)?.id == row.id else { return }
				Task { await self.model.toggleCleared(row) }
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
}

/// Return opens the selected row and Delete removes it, as in Actual.
///
/// Accessibility reads one element per row from the rows already loaded.
/// AppKit's own rows build every cell of every row when they're read, so on
/// a long register each UI test lookup, and VoiceOver, waited seconds.
final class RegisterNSTable: NSTableView {
	weak var coordinator: RegisterTable.Coordinator?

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
		case 51, 117: coordinator?.deleteSelected()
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
			NSLayoutConstraint.activate([button.centerXAnchor.constraint(equalTo: centerXAnchor), button.centerYAnchor.constraint(equalTo: centerYAnchor)])
		} else {
			label.lineBreakMode = .byTruncatingTail
			label.translatesAutoresizingMaskIntoConstraints = false
			label.alignment = column.isNumeric ? .right : .left
			addSubview(label)
			textField = label
			let trailing = column == .notes ? mark.leadingAnchor : trailingAnchor
			if column == .notes {
				mark.translatesAutoresizingMaskIntoConstraints = false
				addSubview(mark)
				NSLayoutConstraint.activate([
					mark.trailingAnchor.constraint(equalTo: trailingAnchor),
					mark.centerYAnchor.constraint(equalTo: centerYAnchor),
					mark.widthAnchor.constraint(equalToConstant: 18),
					mark.heightAnchor.constraint(equalToConstant: 18)
				])
			}
			NSLayoutConstraint.activate([
				label.leadingAnchor.constraint(equalTo: leadingAnchor),
				label.trailingAnchor.constraint(equalTo: trailing),
				label.centerYAnchor.constraint(equalTo: centerYAnchor)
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
		guard column == .notes, let text = row?.notes else { return super.menu(for: event) }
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
				TagColorPopover.show(tag: chip.name, current: current, relativeTo: rect, of: self) { context.setTagColor(chip.name, $0) }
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
			label.stringValue = row.shortDate(thisYear: model.thisYear)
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
			label.attributedStringValue = text
		case .envelope:
			label.stringValue = row.envelopeText
			label.textColor = row.amount > 0 && !row.isTransfer ? Self.income : ColorToken.textSecondary.nsColor
		case .notes:
			let text = row.notes ?? ""
			MainActor.assumeIsolated { label.attributedStringValue = RegisterNotesText.attributed(text, tags: context.tags) }
			label.setAccessibilityLabel(text)
			mark.isHidden = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
			mark.note = text
			mark.tags = context.tags
			mark.setTagColor = context.isReadOnly ? nil : context.setTagColor
			mark.clicked = { [weak self] in
				guard let self, let row = self.row else { return }
				self.notesContext.edit(row)
			}
		case .amount:
			label.stringValue = (row.amount > 0 ? "+" : "") + model.format.amount(row.amount)
			label.font = Self.amountFont
			label.textColor = row.amount > 0 && !row.isTransfer ? Self.income : ColorToken.textPrimary.nsColor
		case .balance:
			label.stringValue = row.runningBalance.map { model.format.amount($0) } ?? ""
			label.textColor = ColorToken.textSecondary.nsColor
			label.font = figures
		}
	}
}

/// A selected row in the accent's soft tint, with its text left as it is, instead of the system accent's solid fill.
final class AccentRowView: NSTableRowView {
	static var selectionColor: NSColor { ColorToken.accentSoft.nsColor }

	override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }

	override func drawSelection(in dirtyRect: NSRect) {
		Self.selectionColor.setFill()
		bounds.fill()
	}
}
