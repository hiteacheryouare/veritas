import Foundation
import Observation
import VeritasCore

extension RegisterRow: Identifiable {}
extension PayeeDetail: Identifiable {}
extension AccountDetail: Identifiable {}

/// How a register row's payee reads (R-XFER-2): a transfer is "→ To Savings"
/// or "← From Savings", never a bare payee. A report's drill-down rows read
/// the same way.
public struct PayeeText: Hashable, Sendable {
	public let direction: String?
	public let text: String

	/// VAL-3.9: a derived row reads "Value update".
	public init(_ row: RegisterRow) {
		if row.valueUpdate {
			self.init(payee: "Value update", amount: row.amount, isTransfer: false)
		} else {
			self.init(payee: row.payeeName, amount: row.amount, isTransfer: row.transferAccountId != nil)
		}
	}

	public init(_ row: ReportTransaction) {
		self.init(payee: row.payee, amount: row.amount, isTransfer: row.transferAccountId != nil)
	}

	public init(payee: String?, amount: Int64, isTransfer: Bool) {
		let name = payee ?? ""
		if isTransfer {
			direction = amount < 0 ? "→" : "←"
			text = amount < 0 ? "To \(name)" : "From \(name)"
		} else {
			direction = nil
			text = name
		}
	}

	/// A payee as a picker lists it. A rule doesn't know which way its money moves, so its transfer
	/// payees read "To or from Savings", with no arrow.
	public init(_ payee: PayeeDetail, receives: Bool?) {
		guard payee.transferAccountId != nil, receives == nil else {
			self.init(payee: payee.name, amount: receives == true ? 1 : -1, isTransfer: payee.transferAccountId != nil)
			return
		}
		self.init(direction: nil, text: "To or from \(payee.name)")
	}

	private init(direction: String?, text: String) {
		self.direction = direction
		self.text = text
	}

	public var spoken: String { text }
	public var label: String { [direction, text].compactMap(\.self).joined(separator: " ") }
}

public extension RegisterRow {
	var isTransfer: Bool { transferAccountId != nil }
	var isSplit: Bool { !lines.isEmpty }
	/// Whether Mark as Interest is in its menu.
	var canBeMarkedAsInterest: Bool { amount > 0 && !isTransfer && !isInterest }

	/// The Envelope column: a split names its lines' count.
	var envelopeText: String {
		if isSplit { return lines.count == 1 ? "Split, 1 line" : "Split, \(lines.count) lines" }
		return categoryName ?? ""
	}

	/// "Nov 9" this year, "Nov 9, 2025" otherwise.
	func shortDate(thisYear: Int32) -> String {
		let parts = date.split(separator: "-").compactMap { Int($0) }
		guard parts.count == 3 else { return date }
		return DatePreferences.text(civil: date, withYear: parts[0] != Int(thisYear))
	}
}

/// Which session and edit a register's totals were read at.
struct RegisterTotalsStamp: Equatable {
	let session: Int
	let change: Int
}

/// A register: one account, the on- or off-budget accounts, or all of them,
/// fetched a page at a time so scrolling costs only the rows shown (R-PERF-3).
@MainActor
@Observable
public final class RegisterModel {
	public static let pageSize = 250

	public let scope: RegisterScope
	public static let unfiltered = RegisterFilter(search: nil, status: nil, from: nil, to: nil, categoryId: nil, payeeId: nil, uncategorized: false)
	public var filter = RegisterModel.unfiltered
	public var sort = RegisterSort(key: .date, ascending: false)
	/// The graph above the register, over the date filter or from the first row, and never past today (ST-9.8, ST-9.9).
	public private(set) var history: BalanceHistory?
	/// False when the range holds no more than a day, so there's nothing to draw.
	public private(set) var hasGraph = true
	public private(set) var tags: [TagSummary] = []
	/// The header's figures over the whole scope, and the filter's sum while one is set (ST-12).
	public private(set) var totals: RegisterTotals?
	public private(set) var total = 0
	/// False until the first load has finished, so the screen can show it's loading.
	public private(set) var hasLoaded = false
	/// Why the figures on this page couldn't be read, until a read works.
	public private(set) var failure: LoadFailure?
	/// Why a page after the first couldn't be read, by page. The rows around it stay.
	public private(set) var pageFailures: [Int: LoadFailure] = [:]
	/// Goes up whenever the rows change, so the table reloads.
	public private(set) var revision = 0
	public var selection: Set<String> = []
	/// Whether the core would make a transfer of the two selected rows.
	public private(set) var canMakeTransfer = false
	/// Mark as Move Money, while it asks where the money is from (LN-17).
	public var linking: LinkMoneyModel?
	public var isReconciling = false

	@ObservationIgnored private var pages: [Int: [RegisterRow]] = [:]
	/// The rows before the latest reload, drawn until their page comes back,
	/// so a reload never blanks the register.
	@ObservationIgnored private var stalePages: [Int: [RegisterRow]] = [:]
	@ObservationIgnored private var loading: Set<Int> = []
	@ObservationIgnored private var generation = 0
	/// The row of the tag the filter names, so the filter stays on it under a new name.
	@ObservationIgnored private var filteredTag: (id: String, name: String)?
	/// Called with the row range a late page filled or couldn't, so the table reloads just those.
	@ObservationIgnored public var rowsArrived: ((Range<Int>) -> Void)?
	@ObservationIgnored let workspace: WorkspaceModel

	public init(workspace: WorkspaceModel, scope: RegisterScope) {
		self.workspace = workspace
		self.scope = scope
		if case .account = scope {} else { totals = workspace.seenRegisterTotals(scope) }
	}

	public var format: MoneyFormat { workspace.format }

	/// The widths a person dragged this register's columns to, kept per budget on this Mac.
	public var columnWidths: RegisterColumnWidths {
		get { workspace.registerColumnWidths(scope) }
		set { workspace.rememberRegisterColumnWidths(newValue, for: scope) }
	}
	public var isReadOnly: Bool { workspace.readOnly != nil }

	public var accountID: String? {
		if case .account(let id) = scope { return id }
		return nil
	}

	/// More than one account's rows: no running balance and no Reconcile.
	public var isCombined: Bool { accountID == nil }

	/// The running balance is the account's, so it shows only in date order,
	/// newest or oldest first (v36, as Actual 26.12), with no filter. Contract
	/// v9 keeps the running balance under a date range, so only the other
	/// filters hide it.
	public var showsBalance: Bool {
		accountID != nil && sort.key == .date && isUnfilteredButDates
	}

	private var isUnfilteredButDates: Bool {
		(filter.search ?? "").isEmpty && filter.status == nil && filter.categoryId == nil && filter.payeeId == nil
			&& !filter.uncategorized && filter.tag == nil
	}

	public var isUnfiltered: Bool {
		isUnfilteredButDates && filter.from == nil && filter.to == nil
	}

	/// Starts over from the first page, as after any change.
	public func load() async {
		defer { hasLoaded = true }
		await followRenamedTag()
		generation += 1
		stalePages = pages.merging(stalePages) { fresh, _ in fresh }
		pages = [:]
		pageFailures = [:]
		loading = []
		await fetch(page: 0)
		revision += 1
		Signposts.pageReady()
		guard failure == nil else { return }
		await loadTotals()
		await loadChart()
		await refreshMakeTransfer()
	}

	/// A rename in Settings, or ⌘Z after one, would otherwise leave the filter on a name no note has.
	private func followRenamedTag() async {
		if filteredTag?.name != filter.tag { filteredTag = nil }
		guard let name = filter.tag, let tags = await workspace.report({ try await $0.tags() }), filter.tag == name else { return }
		if let id = filteredTag?.id, let row = tags.first(where: { $0.id == id }) {
			filteredTag = (id, row.name)
			if row.name != name { filter.tag = row.name }
		} else if let id = tags.first(where: { $0.name == name })?.id {
			filteredTag = (id, name)
		}
	}

	private func loadTotals() async {
		let (scope, filter, generation, stamp) = (scope, filter, generation, workspace.registerTotalsStamp)
		let read = await workspace.report { try await $0.registerTotals(scope, filter: filter) }
		guard generation == self.generation, let read else { return }
		totals = read
		if isCombined, filter == Self.unfiltered { workspace.rememberRegisterTotals(read, for: scope, readAt: stamp) }
	}

	private func loadChart() async {
		tags = await workspace.report { try await $0.tags() } ?? []
		guard workspace.canPlanTransfers else { return }
		let (scope, filter, today, generation) = (scope, filter, WorkspaceModel.today(), generation)
		let read = await workspace.report { session -> BalanceHistory? in
			let first = if let from = filter.from { from } else { try await session.registerFirstDate(scope, today: today) }
			let last = min(filter.to ?? today, today)
			guard let first, first < last else { return nil }
			return try await session.registerBalanceHistory(scope, from: first, to: last)
		}
		guard generation == self.generation else { return }
		history = read ?? nil
		if let read { hasGraph = read != nil }
	}

	/// The row, fetching its page if it isn't loaded yet.
	public func row(at index: Int) -> RegisterRow? {
		if let row = loadedRow(at: index) { return row }
		let page = index / Self.pageSize
		if pages[page] == nil, pageFailures[page] == nil, !loading.contains(page) {
			Task { await fetch(page: page) }
		}
		return Self.row(at: index, in: stalePages)
	}

	/// The row if its page is loaded, without fetching, for readers that walk
	/// every row, such as accessibility.
	public func loadedRow(at index: Int) -> RegisterRow? {
		Self.row(at: index, in: pages)
	}

	private static func row(at index: Int, in pages: [Int: [RegisterRow]]) -> RegisterRow? {
		let page = index / pageSize
		guard let rows = pages[page] else { return nil }
		let offset = index - page * pageSize
		return rows.indices.contains(offset) ? rows[offset] : nil
	}

	public func index(of id: String) -> Int? {
		for (page, rows) in pages {
			if let offset = rows.firstIndex(where: { $0.id == id }) { return page * Self.pageSize + offset }
		}
		return nil
	}

	public var loadedRows: [RegisterRow] {
		pages.keys.sorted().flatMap { pages[$0] ?? [] }
	}

	private func fetch(page: Int) async {
		guard !loading.contains(page) else { return }
		loading.insert(page)
		let generation = generation
		let (scope, filter, sort) = (scope, filter, sort)
		let offset = UInt64(page * Self.pageSize)
		let answer = await workspace.attempt { try await $0.register(scope, filter: filter, sort: sort, offset: offset, limit: UInt64(Self.pageSize)) }
		guard generation == self.generation else { return }
		loading.remove(page)
		if case .failure(let error)? = answer {
			if page == 0 {
				failure = LoadFailure(error, loading: isCombined ? .combinedRegister : .account, after: failure)
			} else {
				pageFailures[page] = LoadFailure(error, loading: .combinedRegister, after: pageFailures[page])
				stalePages[page] = nil
				rowsArrived?(rows(on: page))
			}
		}
		guard case .success(let result)? = answer else { return }
		if page == 0 { failure = nil }
		pageFailures[page] = nil
		total = Int(result.total)
		pages[page] = result.rows
		stalePages[page] = nil
		stalePages = stalePages.filter { $0.key * Self.pageSize < total }
		let start = page * Self.pageSize
		rowsArrived?(start..<(start + result.rows.count))
	}

	/// The rows a page covers, whether or not they could be read.
	public func rows(on page: Int) -> Range<Int> {
		let start = min(page * Self.pageSize, total)
		return start..<min(start + Self.pageSize, total)
	}

	/// Reads again every page that failed.
	public func retryPages() async {
		for page in pageFailures.keys.sorted() { await fetch(page: page) }
	}

	public func setSort(_ key: RegisterSortKey, ascending: Bool) async {
		sort = RegisterSort(key: key, ascending: ascending)
		await load()
	}

	/// Filtered down to nothing: the register says so instead of standing empty.
	public var matchesNothing: Bool { hasLoaded && total == 0 && !isUnfiltered }

	public func clearFilters() async {
		await setFilter { $0 = Self.unfiltered }
	}

	/// Only the transactions that carry `tag`.
	public func show(tagged tag: String) async {
		await setFilter {
			$0 = Self.unfiltered
			$0.tag = tag
		}
	}

	public func setFilter(_ change: (inout RegisterFilter) -> Void) async {
		let old = filter.search
		change(&filter)
		let isSearch = filter.search != old
		if isSearch { searchesInFlight += 1 }
		defer { if isSearch { searchesInFlight -= 1 } }
		await load()
	}

	public private(set) var searchesInFlight = 0
	public var isSearching: Bool { searchesInFlight > 0 }

	public var selectedRows: [RegisterRow] {
		loadedRows.filter { selection.contains($0.id) }
	}

	@discardableResult
	public func setCleared(_ ids: [String], _ cleared: Bool) async -> Bool {
		guard !ids.isEmpty else { return false }
		return await workspace.perform(.setCleared(transactionIds: ids, cleared: cleared))
	}

	public func toggleCleared(_ row: RegisterRow) async {
		guard !row.reconciled else { return }
		await setCleared([row.id], !row.cleared)
	}

	/// DEBT-6 A.5: deleting a loan's side of a payment deletes the whole
	/// split it came from, so the confirmation names what goes with it.
	public func paymentsDeleted(with rows: [RegisterRow]) async -> [RegisterRow] {
		var payments: [RegisterRow] = []
		for id in Set(rows.compactMap(\.counterpartParentId)).sorted() {
			if let payment = await workspace.report({ try await $0.registerRow(id) }) { payments.append(payment) }
		}
		return payments
	}

	/// "Checking: To Car loan 331.80, Loan interest 80.20", for a payment's confirmation.
	public func describe(_ payment: RegisterRow) -> String {
		let lines = payment.lines.map { line in
			let name = line.transferAccountId == nil ? (line.categoryName ?? EnvelopeWords.uncategorized) : "To \(line.payeeName ?? "")"
			return "\(name) \(format.amount(abs(line.amount)))"
		}
		return "\(payment.accountName): \(lines.joined(separator: ", "))"
	}

	/// One undo step. The core skips a row that another row's delete already took, such as a transfer's other side.
	@discardableResult
	public func delete(_ ids: [String]) async -> Bool {
		guard !ids.isEmpty, await workspace.perform(.deleteTransactions(transactionIds: ids)) else { return false }
		selection.subtract(ids)
		return true
	}

	/// The copy's id is picked here so it can be selected.
	public func duplicate(_ id: String) async {
		let copy = UUID().uuidString.lowercased()
		if await workspace.perform(.duplicateTransaction(transactionId: id, newId: copy)) {
			selection = [copy]
		}
	}

	public func refreshMakeTransfer() async {
		let ids = selection.sorted()
		guard ids.count == 2, !isReadOnly else {
			canMakeTransfer = false
			return
		}
		let answer = await workspace.report { try await $0.canMakeTransfer(ids) } ?? false
		guard selection.sorted() == ids else { return }
		canMakeTransfer = answer
	}

	/// Joins the two selected rows, or opens `linking` when the core has something to ask first.
	@discardableResult
	public func makeTransfer() async -> Bool {
		guard canMakeTransfer else { return false }
		let ids = selection.sorted()
		guard let asked = await workspace.report({ try await $0.linkingQuestion(ids) }) else { return false }
		if let question = asked {
			var rows: [RegisterRow] = []
			for id in ids {
				guard let row = await workspace.report({ try await $0.registerRow(id) }) else { return false }
				rows.append(row)
			}
			guard rows.count == 2, selection.sorted() == ids else { return false }
			let outsideFirst = rows[0].accountId == question.outsideAccountId
			linking = LinkMoneyModel(workspace: workspace, from: rows[outsideFirst ? 0 : 1], to: rows[outsideFirst ? 1 : 0], question: question)
			return false
		}
		let done = await workspace.perform(.makeTransfer(transactionIds: ids, envelope: nil))
		await refreshMakeTransfer()
		return done
	}

	public func unlock(_ id: String) async {
		await workspace.perform(.unlockReconciled(transactionId: id))
	}

	public var thisYear: Int32 {
		Month(date: WorkspaceModel.today())?.year ?? 2026
	}
}
