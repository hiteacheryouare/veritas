#if DEBUG
import Foundation
import VeritasCore
import VeritasKit

/// Accounts and registers for the stub budget: the register mockup's rows on
/// top of three years of made-up history, so paging and scrolling get real
/// volume. Everything is editable in memory.
final class StubAccounts: @unchecked Sendable {
	struct Txn {
		var id: String
		var account: String
		var date: String
		var amount: Int64
		var payee: String?
		var category: String?
		var notes: String?
		var cleared: Bool
		var reconciled: Bool
		var transfer: String?
		var counterpart: String?
		var lines: [RegisterLine] = []
		var startingBalance = false
	}

	let lock = NSLock()
	/// The stub budget's accounts, which the Bills and Rules stubs name too.
	static let seed: [AccountDetail] = [
		StubAccounts.account("checking", "Checking"), StubAccounts.account("savings", "Savings"), StubAccounts.account("visa", "Credit card"),
		StubAccounts.account("brokerage", "Brokerage", offBudget: true), StubAccounts.account("carloan", "Car loan", offBudget: true),
		StubAccounts.account("oldcard", "Old store card", closed: true)
	]
	private(set) var accounts: [AccountDetail] = StubAccounts.seed

	/// A saved row and its transfer counterpart, for the VAL-8.4 stub.
	func legs(_ id: String) -> [(account: String, date: String, amount: Int64)] {
		lock.withLock {
			guard let txn = txns.first(where: { $0.id == id }) else { return [] }
			let mirror = txn.counterpart.flatMap { other in txns.first { $0.id == other } }
			return ([txn] + (mirror.map { [$0] } ?? [])).map { ($0.account, $0.date, $0.amount) }
		}
	}
	private var payees: [String: PayeeDetail] = [:]
	private(set) var txns: [Txn] = []
	private var notes: [String: String] = ["checking": "Joint with Sam. Statement closes on the 9th."]
	private var tagState: [(id: String, name: String, color: String?, hidden: Bool, count: UInt64)] = [
		("medical", "medical", "#0F8A9A", false, 14), ("gift", "gift", "#5A6614", false, 11), ("reimbursable", "reimbursable", "#5D6B82", false, 9),
		("donation", "donation", nil, false, 6), ("japan-trip", "japan-trip", nil, false, 4), ("side-gig", "side-gig", nil, false, 3)
	]
	private var tagDescriptions = ["medical": "Receipts for the FSA", "reimbursable": "Work pays these back"]
	private var reconciledAt: [String: String] = [:]

	static let categories: [String: String] = [
		"groceries": "Groceries", "dining": "Dining out", "gas": "Gas", "household": "Household", "rent": "Rent",
		"electric": "Electric", "internet": "Internet", "hobbies": "Hobbies", "gifts": "Gifts", "paycheck": "Paycheck",
		"principal": "Car loan payment", "interest": "Loan interest", "savingsfund": "Savings", "investing": "Investments"
	]
	private var kinds: [String: CategoryKind] = ["principal": .debtPrincipal, "savingsfund": .savings, "investing": .savings, "paycheck": .income]
	var loans: [String: LoanTerms] = ["carloan": LoanTerms(rateE8: 9_800_000, payment: 41_200, paymentDay: 12, lender: "Lakeshore Credit Union")]
	private var created: [String: String] = [:]
	var pinnedLabels: [String: String] = [:]

	static func account(_ id: String, _ name: String, offBudget: Bool = false, closed: Bool = false) -> AccountDetail {
		AccountDetail(id: id, name: name, offBudget: offBudget, closed: closed, groupId: nil, cleared: 0, uncleared: 0, total: 0, note: nil, lastReconciled: nil)
	}

	init() {
		for (id, name) in [("fernwood", "Fernwood Market"), ("bistro", "Corner Bistro"), ("payroll", "Northwind Payroll"), ("maple", "Maple Court Apartments"), ("quickfuel", "Roadside Fuel"), ("harbor", "Harbor Electric"), ("pharmacy", "Lakeside Pharmacy"), ("clinic", "Northside Clinic"), ("bookshop", "Riverside Books"), ("fiber", "Fiberline")] {
			payees[id] = PayeeDetail(id: id, name: name, transferAccountId: nil, favorite: id == "fernwood", learnCategories: true, transactions: 0)
		}
		for account in accounts {
			payees["to-\(account.id)"] = PayeeDetail(id: "to-\(account.id)", name: account.name, transferAccountId: account.id, favorite: false, learnCategories: false, transactions: 0)
		}
		var next = 0
		func add(_ account: String, _ date: String, _ amount: Int64, _ payee: String?, _ category: String?, _ notes: String? = nil, cleared: Bool = true, reconciled: Bool = false) {
			next += 1
			txns.append(Txn(id: "t\(next)", account: account, date: date, amount: amount, payee: payee, category: category, notes: notes, cleared: cleared, reconciled: reconciled, transfer: nil, counterpart: nil))
		}
		func transfer(_ from: String, _ to: String, _ date: String, _ amount: Int64, category: String? = nil, notes: String? = nil, cleared: Bool = true) {
			next += 1
			let a = "t\(next)"
			next += 1
			let b = "t\(next)"
			txns.append(Txn(id: a, account: from, date: date, amount: -amount, payee: "to-\(to)", category: category, notes: notes, cleared: cleared, reconciled: false, transfer: to, counterpart: b))
			txns.append(Txn(id: b, account: to, date: date, amount: amount, payee: "to-\(from)", category: nil, notes: notes, cleared: cleared, reconciled: false, transfer: from, counterpart: a))
		}
		// Three years of history before the mockup's month and a half.
		let calendar = Calendar.current.civil
		var day = calendar.date(from: DateComponents(year: 2023, month: 10, day: 1)) ?? AppClock.shared.now
		let end = calendar.date(from: DateComponents(year: 2026, month: 10, day: 9)) ?? AppClock.shared.now
		var seed: UInt64 = 7
		func random(_ bound: Int64) -> Int64 {
			seed = seed &* 6364136223846793005 &+ 1442695040888963407
			return Int64((seed >> 33) % UInt64(bound))
		}
		let gigs: [(String, String, Int64)] = [("fernwood", "groceries", 9_000), ("bistro", "dining", 6_500), ("quickfuel", "gas", 5_000), ("bookshop", "hobbies", 3_800), ("pharmacy", "household", 3_000)]
		while day < end {
			let text = TransactionEditorModel.civilDate(day)
			let dayOfMonth = calendar.component(.day, from: day)
			if dayOfMonth == 1 { add("checking", text, -165_000, "maple", "rent", reconciled: true) }
			if dayOfMonth == 3 || dayOfMonth == 20 { add("checking", text, 193_720, "payroll", "paycheck", reconciled: true) }
			if dayOfMonth == 10 { add("checking", text, -(7_000 + random(3_000)), "harbor", "electric", reconciled: true) }
			if dayOfMonth == 12 { transfer("checking", "carloan", text, 41_200, category: "principal", notes: "Car loan payment") }
			if random(3) == 0 {
				let gig = gigs[Int(random(Int64(gigs.count)))]
				add(random(4) == 0 ? "visa" : "checking", text, -(gig.2 / 2 + random(gig.2)), gig.0, gig.1, reconciled: true)
			}
			day = calendar.date(byAdding: .day, value: 1, to: day) ?? end
		}
		add("checking", "2026-10-10", -8_836, "harbor", "electric")
		transfer("checking", "carloan", "2026-10-12", 41_200, category: "principal", notes: "Debt paydown 331.80, interest 80.20")
		add("checking", "2026-10-20", 193_720, "payroll", "paycheck")
		add("checking", "2026-10-28", -4_175, "quickfuel", "gas")
		add("checking", "2026-10-31", -5_820, "fernwood", "groceries", "Party supplies #gift")
		add("checking", "2026-11-01", -165_000, "maple", "rent")
		add("checking", "2026-11-03", 193_720, "payroll", "paycheck")
		transfer("savings", "checking", "2026-11-04", 15_000)
		transfer("checking", "visa", "2026-11-06", 35_000)
		add("checking", "2026-11-07", -6_430, "bistro", "dining", "Dinner with Sam #reimbursable", cleared: false)
		transfer("checking", "savings", "2026-11-08", 20_000, cleared: false)
		add("checking", "2026-11-09", -8_214, "fernwood", "groceries", "Includes prescription #medical", cleared: false)
		add("savings", "2023-09-30", 1_240_000, nil, nil, "Starting balance")
		add("brokerage", "2023-09-30", 3_180_000, nil, nil, "Starting balance")
		add("carloan", "2023-09-30", -2_480_000, nil, nil, "Starting balance")
		add("checking", "2023-09-30", 240_000, nil, nil, "Starting balance")
		recount()
	}

	private func recount() {
		for index in accounts.indices {
			let rows = txns.filter { $0.account == accounts[index].id }
			let cleared = rows.filter(\.cleared).reduce(0) { $0 + $1.amount }
			let total = rows.reduce(0) { $0 + $1.amount }
			accounts[index].cleared = cleared
			accounts[index].uncleared = total - cleared
			accounts[index].total = total
			accounts[index].note = notes[accounts[index].id]
			accounts[index].lastReconciled = reconciledAt[accounts[index].id]
		}
		for id in payees.keys {
			payees[id]?.transactions = UInt64(txns.filter { $0.payee == id }.count)
		}
	}

	func list() -> AccountList {
		lock.withLock { AccountList(accounts: accounts.filter { !$0.closed } + accounts.filter(\.closed), groups: []) }
	}

	func totals(today: String) -> AccountTotals {
		lock.withLock {
			let balance = { (matches: (AccountDetail) -> Bool) in self.accounts.filter(matches).reduce(0) { $0 + $1.total } }
			let later = txns.filter { $0.date > today }.reduce(0) { $0 + $1.amount }
			let onBudget = balance { !$0.closed && !$0.offBudget }
			let offBudget = balance { !$0.closed && $0.offBudget }
			let closed = balance(\.closed)
			return AccountTotals(
				onBudget: onBudget, offBudget: offBudget, netWorth: onBudget + offBudget + closed - later,
				gap: closed == later ? nil : NetWorthGap(closed: closed, deleted: 0, later: later)
			)
		}
	}

	func receive(_ account: AccountDetail) {
		lock.withLock { accounts.append(account) }
	}

	func sidebar() -> [SidebarGroup] {
		lock.withLock {
			let open = accounts.filter { !$0.closed }
			let item = { (account: AccountDetail) in SidebarAccount(id: account.id, name: account.name, balance: account.total) }
			return [
				SidebarGroup(name: "Cash", accounts: open.filter { ["checking", "savings"].contains($0.id) || (!$0.offBudget && !["visa", "checking", "savings"].contains($0.id)) }.map(item)),
				SidebarGroup(name: "Credit", accounts: open.filter { $0.id == "visa" }.map(item), isLiability: true),
				SidebarGroup(name: "Investments", accounts: open.filter { $0.offBudget && loans[$0.id] == nil }.map(item)),
				SidebarGroup(name: "Loans", accounts: open.filter { $0.offBudget && loans[$0.id] != nil }.map(item), isLiability: true, isLoans: true)
			].filter { !$0.accounts.isEmpty }
		}
	}

	private func row(_ txn: Txn, balance: Int64?) -> RegisterRow {
		let payee = txn.payee.flatMap { payees[$0] }
		let tags = (txn.notes ?? "").split(separator: " ").filter { $0.hasPrefix("#") }.map { String($0.dropFirst()) }
		return RegisterRow(
			id: txn.id, accountId: txn.account, accountName: accounts.first { $0.id == txn.account }?.name ?? "",
			date: txn.date, amount: txn.amount, payeeId: txn.payee, payeeName: payee?.name, categoryId: txn.category,
			categoryName: txn.category.flatMap(categoryName), notes: txn.notes, tags: tags, cleared: txn.cleared,
			reconciled: txn.reconciled, transferAccountId: txn.transfer, counterpartId: txn.counterpart,
			counterpartParentId: txn.counterpart.flatMap { line in txns.first { $0.lines.contains { $0.id == line } }?.id }, lines: txn.lines,
			splitDifference: nil, startingBalance: txn.startingBalance, scheduleId: nil, needsActual: nil, runningBalance: balance
		)
	}

	func register(_ scope: RegisterScope, filter: RegisterFilter, sort: RegisterSort, offset: UInt64, limit: UInt64) -> RegisterPage {
		lock.withLock {
			var rows = txns.filter { txn in
				switch scope {
				case .account(let id): return txn.account == id
				case .onBudget: return accounts.first { $0.id == txn.account }.map { !$0.offBudget && !$0.closed } ?? false
				case .offBudget: return accounts.first { $0.id == txn.account }.map { $0.offBudget && !$0.closed } ?? false
				case .all: return true
				}
			}
			rows.sort { ($0.date, $0.id) > ($1.date, $1.id) }
			var balances: [String: Int64] = [:]
			if case .account = scope {
				var running = rows.reduce(0) { $0 + $1.amount }
				for txn in rows {
					balances[txn.id] = running
					running -= txn.amount
				}
			}
			let search = (filter.search ?? "").lowercased()
			rows = rows.filter { txn in
				if !search.isEmpty {
					let text = [txn.payee.flatMap { payees[$0]?.name }, txn.category.flatMap { Self.categories[$0] }, txn.notes].compactMap(\.self).joined(separator: " ").lowercased()
					if !text.contains(search) { return false }
				}
				if let status = filter.status {
					switch status {
					case .uncleared: if txn.cleared { return false }
					case .cleared: if !txn.cleared || txn.reconciled { return false }
					case .reconciled: if !txn.reconciled { return false }
					}
				}
				if let from = filter.from, txn.date < from { return false }
				if let to = filter.to, txn.date > to { return false }
				if let category = filter.categoryId, txn.category != category { return false }
				if filter.uncategorized, txn.category != nil || txn.transfer != nil { return false }
				if let tag = filter.tag, !(txn.notes ?? "").split(separator: " ").contains(Substring("#\(tag)")) { return false }
				return true
			}
			switch sort.key {
			case .date: if sort.ascending { rows.reverse() }
			case .amount: rows.sort { sort.ascending ? $0.amount < $1.amount : $0.amount > $1.amount }
			case .payee: rows.sort { (payees[$0.payee ?? ""]?.name ?? "") < (payees[$1.payee ?? ""]?.name ?? "") }
			case .category: rows.sort { (Self.categories[$0.category ?? ""] ?? "") < (Self.categories[$1.category ?? ""] ?? "") }
			case .notes: rows.sort { ($0.notes ?? "") < ($1.notes ?? "") }
			case .account: rows.sort { $0.account < $1.account }
			}
			let showBalance = sort.key == .date && !sort.ascending && search.isEmpty && filter.status == nil && filter.categoryId == nil && filter.tag == nil
			let page = rows.dropFirst(Int(offset)).prefix(Int(limit)).map { row($0, balance: showBalance ? balances[$0.id] : nil) }
			return RegisterPage(total: UInt64(rows.count), rows: page)
		}
	}

	func registerTotals(_ scope: RegisterScope, filter: RegisterFilter) -> RegisterTotals {
		let rows = register(scope, filter: RegisterFilter(search: nil, status: nil, from: nil, to: nil, categoryId: nil, payeeId: nil, uncategorized: false), sort: RegisterSort(key: .date, ascending: false), offset: 0, limit: 1_000_000)
		let narrowed = register(scope, filter: filter, sort: RegisterSort(key: .date, ascending: false), offset: 0, limit: 1_000_000)
		let isFiltered = filter != RegisterFilter(search: nil, status: nil, from: nil, to: nil, categoryId: nil, payeeId: nil, uncategorized: false)
		func sum(_ rows: [RegisterRow], _ keep: (RegisterRow) -> Bool = { _ in true }) -> Int64 {
			rows.filter(keep).reduce(0) { $0 + $1.amount }
		}
		return RegisterTotals(
			balance: sum(rows.rows), cleared: sum(rows.rows) { $0.cleared }, uncleared: sum(rows.rows) { !$0.cleared },
			filtered: isFiltered ? sum(narrowed.rows) : nil
		)
	}

	/// IMP-12: two live rows in different accounts whose amounts cancel and that aren't transfers yet.
	func canMakeTransfer(_ ids: [String]) -> Bool {
		lock.withLock {
			guard ids.count == 2, ids[0] != ids[1],
			      let first = txns.first(where: { $0.id == ids[0] }), let second = txns.first(where: { $0.id == ids[1] })
			else { return false }
			return first.transfer == nil && second.transfer == nil && first.account != second.account
				&& first.amount + second.amount == 0 && first.lines.isEmpty && second.lines.isEmpty
		}
	}

	func registerRow(_ id: String) throws -> RegisterRow {
		try lock.withLock {
			guard let txn = txns.first(where: { $0.id == id }) else { throw FfiError.NotFound(entity: "transaction", id: id) }
			return row(txn, balance: nil)
		}
	}

	func payeeList() -> [PayeeDetail] {
		lock.withLock { payees.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending } }
	}

	func memory(_ payee: String) -> PayeeMemory? {
		lock.withLock {
			guard let last = txns.filter({ $0.payee == payee && $0.transfer == nil }).max(by: { $0.date < $1.date }) else { return nil }
			return PayeeMemory(categoryId: last.category, amount: last.amount, date: last.date)
		}
	}

	func reconciliation(_ account: String, statement: Int64, isValued: Bool) -> Reconciliation {
		lock.withLock {
			let cleared = txns.filter { $0.account == account && $0.cleared }.reduce(0) { $0 + $1.amount }
			return Reconciliation(cleared: cleared, difference: statement - cleared, offersAdjustment: !isValued)
		}
	}

	/// Handles the account, transaction, reconcile and payee commands, and
	/// says whether it did.
	func perform(_ command: Command) throws -> Bool {
		try lock.withLock {
			defer { recount() }
			switch command {
			case .addTransaction(let draft):
				var added = try make(draft, id: draft.id ?? UUID().uuidString.lowercased())
				pair(&added)
				pairLines(&added, old: [])
				txns.append(added)
			case .editTransaction(let id, let draft):
				guard let index = txns.firstIndex(where: { $0.id == id }) else { throw FfiError.NotFound(entity: "transaction", id: id) }
				if txns[index].reconciled, !draft.cleared {
					throw FfiError.Invalid(message: "This transaction is reconciled. Unlock it before you uncheck cleared.")
				}
				var edited = try make(draft, id: id)
				edited.reconciled = txns[index].reconciled
				edited.counterpart = txns[index].counterpart
				pair(&edited)
				pairLines(&edited, old: txns[index].lines)
				if let i = txns.firstIndex(where: { $0.id == id }) { txns[i] = edited }
			case .deleteTransaction(let id):
				let gone = try removed(by: [id])
				txns.removeAll { gone.contains($0.id) }
			case .deleteTransactions(let ids):
				guard !ids.isEmpty else { throw FfiError.Invalid(message: "Select at least one transaction to delete.") }
				let gone = try removed(by: ids)
				txns.removeAll { gone.contains($0.id) }
			case .duplicateTransaction(let id, let newID):
				guard var copy = txns.first(where: { $0.id == id }) else { throw FfiError.NotFound(entity: "transaction", id: id) }
				copy.id = newID ?? UUID().uuidString
				copy.cleared = false
				copy.reconciled = false
				copy.counterpart = nil
				txns.append(copy)
			case .setCleared(let ids, let cleared):
				for index in txns.indices where ids.contains(txns[index].id) && !txns[index].reconciled {
					txns[index].cleared = cleared
				}
			case .makeTransfer(let ids, let envelope):
				guard ids.count == 2, let a = txns.firstIndex(where: { $0.id == ids[0] }), let b = txns.firstIndex(where: { $0.id == ids[1] }) else {
					throw FfiError.Invalid(message: "Select one transaction in each account, then choose Mark as Move Money.")
				}
				let (first, second) = (txns[a], txns[b])
				txns[a].transfer = second.account
				txns[a].counterpart = second.id
				txns[a].payee = "to-\(second.account)"
				txns[b].transfer = first.account
				txns[b].counterpart = first.id
				txns[b].payee = "to-\(first.account)"
				let sameSide = offBudget(first.account) == offBudget(second.account)
				if sameSide || offBudget(first.account) { txns[a].category = nil }
				if sameSide || offBudget(second.account) { txns[b].category = nil }
				if case .existing(let category)? = envelope { txns[offBudget(first.account) ? b : a].category = category }
			case .unlockReconciled(let id):
				if let index = txns.firstIndex(where: { $0.id == id }) { txns[index].reconciled = false }
			case .addReconcileAdjustment(let account, let statement):
				let cleared = txns.filter { $0.account == account && $0.cleared }.reduce(0) { $0 + $1.amount }
				txns.append(Txn(id: UUID().uuidString, account: account, date: TransactionEditorModel.civilDate(AppClock.shared.now), amount: statement - cleared, payee: nil, category: nil, notes: "Reconciliation balance adjustment", cleared: true, reconciled: false, transfer: nil, counterpart: nil))
			case .finishReconcile(let account, let statement):
				let cleared = txns.filter { $0.account == account && $0.cleared }.reduce(0) { $0 + $1.amount }
				if cleared == statement {
					for index in txns.indices where txns[index].account == account && txns[index].cleared { txns[index].reconciled = true }
				}
				reconciledAt[account] = String(Int(AppClock.shared.now.timeIntervalSince1970 * 1000))
			case .createAccount(let new):
				let id = "acct-\(accounts.count)"
				let offBudget = new.kind.group == .investments || new.kind.group == .loans
				accounts.append(Self.account(id, new.name, offBudget: offBudget))
				if new.kind.isLoan { loans[id] = new.loan ?? LoanTerms(rateE8: nil, payment: nil, paymentDay: nil, lender: nil) }
				payees["to-\(id)"] = PayeeDetail(id: "to-\(id)", name: new.name, transferAccountId: id, favorite: false, learnCategories: false, transactions: 0)
				if new.startingBalance != 0 {
					let owed = new.kind.isOwed
					txns.append(Txn(id: UUID().uuidString, account: id, date: TransactionEditorModel.civilDate(AppClock.shared.now), amount: owed ? -new.startingBalance : new.startingBalance, payee: nil, category: nil, notes: "Starting balance", cleared: true, reconciled: false, transfer: nil, counterpart: nil, startingBalance: true))
				}
			case .renameAccount(let id, let name):
				guard let index = accounts.firstIndex(where: { $0.id == id }) else { throw FfiError.NotFound(entity: "account", id: id) }
				let trimmed = name.trimmingCharacters(in: .whitespaces)
				guard !trimmed.isEmpty else { throw FfiError.Invalid(message: "Enter a name for the account.") }
				accounts[index].name = trimmed
				payees["to-\(id)"]?.name = trimmed
			case .moveAccount(let id, let before):
				guard let index = accounts.firstIndex(where: { $0.id == id }) else { return true }
				let moving = accounts.remove(at: index)
				let at = before.flatMap { b in accounts.firstIndex { $0.id == b } } ?? accounts.count
				accounts.insert(moving, at: at)
			case .setAccountOffBudget(let id, let offBudget, _):
				if let index = accounts.firstIndex(where: { $0.id == id }) { accounts[index].offBudget = offBudget }
			case .setAccountType(let id, let label):
				pinnedLabels[id] = label
			case .setTagColor(let tag, let color): setTag(tag) { $0.color = color }
			case .createTag(let tag): setTag(tag) { $0.color = nil }
			case .addTag(let tag, let color, let description):
				guard !tagState.contains(where: { $0.name == tag }) else { throw FfiError.Invalid(message: "You already have a tag with that name.") }
				setTag(tag) { $0.color = color }
				tagDescriptions[tag] = description
			case .renameTag(let tag, let name):
				guard !tagState.contains(where: { $0.name == name }) else { throw FfiError.Invalid(message: "You already have a tag with that name.") }
				setTag(tag) { $0.name = name }
				tagDescriptions[name] = tagDescriptions.removeValue(forKey: tag)
			case .setTagDescription(let tag, let description): tagDescriptions[tag] = description
			case .setTagsHidden(let tags, let hidden): for tag in tags { setTag(tag) { $0.hidden = hidden } }
			case .deleteTags(let tags): tagState.removeAll { tags.contains($0.name) }
			case .discoverTags: break
			case .setAccountNote(let id, let text):
				let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
				notes[id] = trimmed.isEmpty ? nil : trimmed
			case .closeAccount(let id, let transferTo, let category, _):
				guard let index = accounts.firstIndex(where: { $0.id == id }) else { throw FfiError.NotFound(entity: "account", id: id) }
				let balance = txns.filter { $0.account == id }.reduce(0) { $0 + $1.amount }
				if balance != 0 {
					guard let transferTo else { throw FfiError.Invalid(message: "Choose where the \(balance) left in \(accounts[index].name) goes.") }
					let a = UUID().uuidString, b = UUID().uuidString
					let today = TransactionEditorModel.civilDate(AppClock.shared.now)
					txns.append(Txn(id: a, account: id, date: today, amount: -balance, payee: "to-\(transferTo)", category: category, notes: "Closing account", cleared: true, reconciled: false, transfer: transferTo, counterpart: b))
					txns.append(Txn(id: b, account: transferTo, date: today, amount: balance, payee: "to-\(id)", category: nil, notes: "Closing account", cleared: true, reconciled: false, transfer: id, counterpart: a))
				}
				accounts[index].closed = true
			case .reopenAccount(let id):
				if let index = accounts.firstIndex(where: { $0.id == id }) { accounts[index].closed = false }
			case .renamePayee(let id, let name):
				payees[id]?.name = name.trimmingCharacters(in: .whitespaces)
			case .mergePayees(let target, let others):
				for index in txns.indices where others.contains(txns[index].payee ?? "") { txns[index].payee = target }
				for other in others { payees[other] = nil }
			case .setPayeeFavorite(let id, let favorite):
				payees[id]?.favorite = favorite
			case .setPayeeLearnCategories(let id, let learn):
				payees[id]?.learnCategories = learn
			default:
				return false
			}
			return true
		}
	}

	private func offBudget(_ account: String?) -> Bool {
		accounts.first { $0.id == account }?.offBudget == true
	}

	/// The core's delete, planned before anything is removed: each row, its transfer's other side and its split
	/// lines' partners go together, an id an earlier one already took is skipped, and an id that isn't there is NotFound.
	private func removed(by ids: [String]) throws -> Set<String> {
		var gone: Set<String> = []
		for id in ids where !gone.contains(id) {
			guard let doomed = txns.first(where: { $0.id == id }) else { throw FfiError.NotFound(entity: "transaction", id: id) }
			let partners = Set([doomed.counterpart].compactMap(\.self) + doomed.lines.compactMap(\.counterpartId))
			gone.insert(id)
			gone.formUnion(partners)
		}
		return gone
	}

	/// The core's transfer hooks, as contract v9 will have them: the other
	/// side follows the amount, date, notes and accounts (R-XFER-3); a
	/// same-side pair and the off-budget side carry no envelope.
	private func pair(_ txn: inout Txn) {
		guard let to = txn.transfer else {
			if let old = txn.counterpart { txns.removeAll { $0.id == old } }
			txn.counterpart = nil
			return
		}
		if offBudget(txn.account) == offBudget(to) || offBudget(txn.account) { txn.category = nil }
		let otherID = txn.counterpart ?? UUID().uuidString.lowercased()
		let other = txns.first { $0.id == otherID }
		let mirror = Txn(
			id: otherID, account: to, date: txn.date, amount: -txn.amount, payee: "to-\(txn.account)",
			category: offBudget(txn.account) && !offBudget(to) ? other?.category : nil, notes: txn.notes,
			cleared: other?.cleared ?? txn.cleared, reconciled: other?.reconciled ?? false, transfer: txn.account, counterpart: txn.id
		)
		txns.removeAll { $0.id == otherID }
		txns.append(mirror)
		txn.counterpart = otherID
	}

	/// Actual's transfers inside split lines (DEBT-6 A.4): each transfer line has its own counterpart.
	private func pairLines(_ txn: inout Txn, old: [RegisterLine]) {
		for kept in old where !txn.lines.contains(where: { $0.id == kept.id && $0.transferAccountId == kept.transferAccountId }) {
			if let mirror = kept.counterpartId { txns.removeAll { $0.id == mirror } }
		}
		for index in txn.lines.indices {
			guard let to = txn.lines[index].transferAccountId else { continue }
			let line = txn.lines[index]
			let mirror = old.first { $0.id == line.id && $0.transferAccountId == to }?.counterpartId ?? UUID().uuidString.lowercased()
			let existing = txns.first { $0.id == mirror }
			txns.removeAll { $0.id == mirror }
			txns.append(Txn(id: mirror, account: to, date: txn.date, amount: -line.amount, payee: "to-\(txn.account)", category: nil, notes: line.notes ?? txn.notes, cleared: existing?.cleared ?? txn.cleared, reconciled: existing?.reconciled ?? false, transfer: txn.account, counterpart: line.id))
			txn.lines[index].counterpartId = mirror
		}
	}

	/// End-of-day balances, as contract v9's chart reads them.
	func balanceHistory(_ account: String, from: String, to: String) -> BalanceHistory {
		lock.withLock {
			let rows = txns.filter { $0.account == account }
			func balance(_ day: String) -> Int64 { rows.filter { $0.date <= day }.reduce(0) { $0 + $1.amount } }
			let days = Set(rows.map(\.date).filter { $0 >= from && $0 <= to } + [from, to]).sorted()
			let points = days.map { BalancePoint(date: $0, balance: balance($0)) }
			let first = points.first?.balance ?? 0
			let last = points.last?.balance ?? 0
			return BalanceHistory(points: points, change: Self.change(from: first, to: last))
		}
	}

	private static func change(from first: Int64, to last: Int64) -> BalanceChange? {
		guard first != 0 else { return nil }
		let tenths = Int64((Double(last - first) * 1000 / Double(abs(first))).rounded())
		let way: DebtWay = tenths > 0 ? .less : tenths < 0 ? .more : .same
		let debt = first < 0 && last <= 0 ? DebtChange(tenths: abs(tenths), way: way) : nil
		return BalanceChange(tenths: tenths, debt: debt)
	}

	/// A combined register's chart from the same rows its totals sum (ST-12.8).
	func registerBalanceHistory(_ scope: RegisterScope, from: String, to: String) -> BalanceHistory {
		let unfiltered = RegisterFilter(search: nil, status: nil, from: nil, to: nil, categoryId: nil, payeeId: nil, uncategorized: false)
		let rows = register(scope, filter: unfiltered, sort: RegisterSort(key: .date, ascending: false), offset: 0, limit: 1_000_000).rows
		func balance(_ day: String) -> Int64 { rows.filter { $0.date <= day }.reduce(0) { $0 + $1.amount } }
		let days = Set(rows.map(\.date).filter { $0 >= from && $0 <= to } + [from, to]).sorted()
		return BalanceHistory(points: days.map { BalancePoint(date: $0, balance: balance($0)) }, change: nil)
	}

	/// The earliest row the graph can start at, today's included (ST-9.8).
	func registerFirstDate(_ scope: RegisterScope, today: String) -> String? {
		let unfiltered = RegisterFilter(search: nil, status: nil, from: nil, to: nil, categoryId: nil, payeeId: nil, uncategorized: false)
		return register(scope, filter: unfiltered, sort: RegisterSort(key: .date, ascending: true), offset: 0, limit: 1_000_000).rows
			.map(\.date).filter { $0 <= today }.min()
	}

	/// The register mockup's tags, with invented counts.
	func tagSummaries() -> [TagSummary] {
		lock.withLock { tagState.map { TagSummary(name: $0.name, color: $0.color, hidden: $0.hidden, count: $0.count, id: $0.id) } }
	}

	/// The core orders and folds names as Actual does; these are plain enough for `<`.
	func tagList(search: String, withHidden: Bool) -> TagList {
		lock.withLock {
			let shown = tagState.filter { withHidden || !$0.hidden }.sorted { $0.name < $1.name }
			let found = shown.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
			return TagList(
				tags: found.map { tag in
					ListedTag(id: tag.id, name: tag.name, color: tag.color, description: tagDescriptions[tag.name].flatMap { $0.isEmpty ? nil : $0 }, hidden: tag.hidden, count: tag.count)
				},
				unfiltered: UInt64(shown.count)
			)
		}
	}

	/// A prefix match on the word before the cursor; the core fuzzy-matches.
	func suggestTags(text: String, cursor: UInt32) -> TagCompletion? {
		let utf16 = Array(text.utf16)
		let end = min(Int(cursor), utf16.count)
		var start = end
		while start > 0, !(Character(UnicodeScalar(utf16[start - 1]) ?? " ").isWhitespace) { start -= 1 }
		let word = String(decoding: utf16[start..<end], as: UTF16.self)
		guard word.hasPrefix("#") else { return nil }
		let typed = String(word.drop { $0 == "#" }).lowercased()
		let matches = tagSummaries().filter { !$0.hidden && $0.name.lowercased().hasPrefix(typed) }
		let exact = matches.contains { $0.name == typed }
		return TagCompletion(rangeStart: UInt32(start), rangeEnd: UInt32(end), matches: matches, create: typed.isEmpty || exact ? nil : typed)
	}

	/// Called from `perform`, which holds the lock.
	private func setTag(_ name: String, _ change: (inout (id: String, name: String, color: String?, hidden: Bool, count: UInt64)) -> Void) {
		if let index = tagState.firstIndex(where: { $0.name == name }) {
			change(&tagState[index])
		} else {
			var tag = (id: name, name: name, color: String?.none, hidden: false, count: UInt64(0))
			change(&tag)
			tagState.append(tag)
		}
	}

	func transferQuestion(from: String, to: String) -> TransferQuestion? {
		lock.withLock {
			guard let source = accounts.first(where: { $0.id == from }), let target = accounts.first(where: { $0.id == to }) else { return nil }
			return question(from: source, to: target)
		}
	}

	func linkingQuestion(_ ids: [String]) -> TransferQuestion? {
		let rows = lock.withLock { ids.compactMap { id in txns.first { $0.id == id } } }.sorted { $0.amount < $1.amount }
		guard rows.count == 2 else { return nil }
		return transferQuestion(from: rows[0].account, to: rows[1].account).flatMap { $0.incoming ? $0 : nil }
	}

	/// LN-17 for an envelope no one has picked yet. Called with the lock held.
	private func question(from source: AccountDetail, to target: AccountDetail) -> TransferQuestion? {
		guard source.offBudget != target.offBudget else { return nil }
		let outside = source.offBudget ? source : target
		return TransferQuestion(
			outsideAccountId: outside.id, outsideName: outside.name, incoming: source.offBudget, answer: loans[outside.id] == nil ? nil : .debt, categoryId: nil,
			incomeOffered: source.offBudget && loans[outside.id] == nil, leaves: nil, borrowed: source.offBudget && loans[outside.id] != nil
		)
	}

	func transferPreview(from: String, to: String, amount: Int64) throws -> TransferPreview {
		try lock.withLock {
			guard let source = accounts.first(where: { $0.id == from }), let target = accounts.first(where: { $0.id == to }) else {
				throw FfiError.NotFound(entity: "account", id: from)
			}
			return TransferPreview(
				from: BalanceAfter(accountId: from, now: source.total, after: source.total - amount),
				to: BalanceAfter(accountId: to, now: target.total, after: target.total + amount),
				question: question(from: source, to: target),
				toLoan: !source.offBudget && loans[to] != nil
			)
		}
	}

	func kindTarget(_ kind: CategoryKind) -> KindTarget {
		lock.withLock {
			let ids = kinds.filter { $0.value == kind }.keys.sorted()
			switch ids.count {
			case 0: return .none
			case 1: return .one(categoryId: ids[0])
			default: return .several(categoryIds: ids)
			}
		}
	}

	func kindChangePreview(_ category: String) -> UInt64 {
		lock.withLock { UInt64(txns.filter { $0.category == category && $0.transfer != nil }.count) }
	}

	/// A stand-in for the core's ST-11.6 read, sized from the account's own
	/// rows: entries become adjustments (or Expenses coming back), a move
	/// across the line becomes an Unreviewed transfer, and the latest complete
	/// month's Expenses go with the entries filed there.
	func flipPreview(_ id: String) throws -> OffBudgetFlipPreview {
		try lock.withLock {
			guard let account = accounts.first(where: { $0.id == id }) else { throw FfiError.NotFound(entity: "account", id: id) }
			let toOff = !account.offBudget
			let own = txns.filter { $0.account == id }
			let entries = own.filter { $0.transfer == nil }
			let moves = own.filter { $0.transfer != nil }
			func across(_ txn: Txn) -> Bool { accounts.first { $0.id == txn.transfer }?.offBudget == !toOff }
			let crossing = moves.filter(across)
			let staying = moves.filter { !across($0) }
			var changes: [OffBudgetFlipChange] = []
			func line(_ rows: [Txn], transfer: Bool, _ outcome: FlipOutcome) {
				guard !rows.isEmpty else { return }
				changes.append(OffBudgetFlipChange(transfer: transfer, outcome: outcome, rows: UInt32(rows.count), amount: rows.reduce(0) { $0 + abs($1.amount) }))
			}
			line(staying, transfer: true, toOff ? .offBudgetTransfers : .budgetTransfers)
			line(crossing, transfer: true, .unreviewedTransfers)
			line(entries, transfer: false, toOff ? .adjustments : .expenses)
			let filed = own.filter { $0.category != nil && $0.category != "paycheck" }
			let calendar = Calendar.current.civil
			let month = calendar.date(byAdding: .month, value: -1, to: AppClock.shared.now) ?? AppClock.shared.now
			let parts = calendar.dateComponents([.year, .month], from: month)
			let prefix = String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 1)
			let spent = filed.filter { $0.date.hasPrefix(prefix) && $0.amount < 0 }.reduce(Int64(0)) { $0 - $1.amount }
			let effects = [
				OffBudgetFlipEffect(report: .expenses, before: toOff ? spent : 0, after: toOff ? 0 : spent),
				OffBudgetFlipEffect(report: .netProfit, before: toOff ? -spent : 0, after: toOff ? 0 : -spent)
			]
			let rows = entries.count + 2 * moves.count
			return OffBudgetFlipPreview(
				accountId: id, accountName: account.name, toOffBudget: toOff, needsConfirm: rows > 0 || !filed.isEmpty,
				rowsChanged: UInt32(rows), changes: changes, envelopeEntries: UInt32(filed.count),
				envelopeAmount: filed.reduce(0) { $0 + abs($1.amount) }, interest: nil,
				month: Month(year: Int32(parts.year ?? 0), month: UInt32(parts.month ?? 1)), effects: effects
			)
		}
	}

	func setKind(_ category: String, _ kind: CategoryKind) throws {
		try lock.withLock {
			if kinds[category] == .income, kind != .income {
				throw FfiError.Invalid(message: "This is an income envelope, so it stays income. Pick a spending envelope instead.")
			}
			kinds[category] = kind
		}
	}

	/// `nil` until someone picks a kind for it.
	func storedKind(of category: String) -> CategoryKind? {
		lock.withLock { kinds[category] }
	}

	func kind(of category: String) -> CategoryKind {
		lock.withLock { kinds[category] ?? .expense }
	}

	func named(_ id: String, _ name: String, kind: CategoryKind) {
		lock.withLock {
			created[id] = name
			kinds[id] = kind
		}
	}

	func loanTerms(_ account: String) -> LoanTerms? {
		lock.withLock { loans[account] }
	}

	func setLoanTerms(_ account: String, _ terms: LoanTerms) {
		lock.withLock { loans[account] = terms }
	}

	func isLoan(_ account: String) -> Bool {
		lock.withLock { loans[account] != nil }
	}

	/// A payment on the car loan after the ones it starts with.
	func addLoanPayment(_ amount: Int64, on date: String, notes: String) {
		lock.withLock {
			txns.append(Txn(id: "later-payment", account: "checking", date: date, amount: -amount, payee: "to-carloan", category: "principal", notes: notes, cleared: true, reconciled: false, transfer: "carloan", counterpart: "later-payment-in"))
			txns.append(Txn(id: "later-payment-in", account: "carloan", date: date, amount: amount, payee: "to-checking", category: nil, notes: notes, cleared: true, reconciled: false, transfer: "checking", counterpart: "later-payment"))
			recount()
		}
	}

	/// Interest we add to the car loan, as the core files it.
	func addLoanInterest(_ amount: Int64, on date: String, notes: String? = nil, cleared: Bool = false) {
		addToLoan(amount, id: "loan-interest-\(date)", on: date, payee: ("interest", "Interest"), notes: notes, cleared: cleared)
	}

	/// A line of the bank's own on the car loan.
	func addLoanCharge(_ amount: Int64, on date: String) {
		addToLoan(amount, id: "carloan-charge", on: date, payee: ("harbor-credit", "Harbor Credit Union"), notes: nil, cleared: true)
	}

	private func addToLoan(_ amount: Int64, id: String, on date: String, payee: (id: String, name: String), notes: String?, cleared: Bool) {
		lock.withLock {
			payees[payee.id] = PayeeDetail(id: payee.id, name: payee.name, transferAccountId: nil, favorite: false, learnCategories: false, transactions: 0)
			txns.append(Txn(id: id, account: "carloan", date: date, amount: -amount, payee: payee.id, category: nil, notes: notes, cleared: cleared, reconciled: false, transfer: nil, counterpart: nil))
			recount()
		}
	}

	func loanDefaults(_ loan: String) -> LoanPaymentDefaults {
		lock.withLock {
			guard let last = txns.filter({ $0.account == loan && $0.transfer != nil && $0.amount > 0 }).max(by: { $0.date < $1.date }) else {
				return LoanPaymentDefaults(fromAccountId: nil, total: loans[loan]?.payment, interest: nil, escrow: nil, principalCategoryId: nil, interestCategoryId: nil, escrowCategoryId: nil)
			}
			return LoanPaymentDefaults(fromAccountId: last.transfer, total: last.amount, interest: 8_020, escrow: nil, principalCategoryId: "principal", interestCategoryId: "interest", escrowCategoryId: nil)
		}
	}

	/// DEBT-2.1, DEBT-2.2, DEBT-2.3 and DEBT-4 with invented figures.
	func loanPreview(_ loan: String, total: Int64, interest: Int64, escrow: Int64, fees: Int64) -> LoanPaymentPreview {
		lock.withLock {
			let outstanding = max(0, -(accounts.first { $0.id == loan }?.total ?? 0))
			let principal = total - interest - escrow - fees
			let rate = loans[loan]?.rateE8
			let estimate = rate.map { (outstanding * ($0 / 10_000) + 60_000) / 120_000 }
			let problem: LoanPaymentProblem? = principal < 0 ? .paymentTooSmall(shortBy: -principal) : principal > outstanding ? .paysOff(credit: principal - outstanding) : nil
			return LoanPaymentPreview(principal: principal, outstanding: outstanding, estimate: estimate, due: nil, rateE8: rate, problem: problem, principalFunding: 0, principalFundingAsked: 0, asks: nil)
		}
	}

	func recordLoanPayment(_ payment: LoanPaymentDraft) throws {
		try lock.withLock {
			defer { recount() }
			let principal = payment.total - payment.interest - payment.escrow - payment.fees
			guard principal >= 0 else { throw FfiError.Invalid(message: "The interest is more than the payment.") }
			var lender: String?
			if let name = loans[payment.loanAccountId]?.lender {
				lender = payees.values.first { $0.name == name }?.id
				if lender == nil {
					lender = "payee-\(payees.count)"
					payees[lender!] = PayeeDetail(id: lender!, name: name, transferAccountId: nil, favorite: false, learnCategories: true, transactions: 0)
				}
			}
			let parent = payment.id ?? UUID().uuidString.lowercased()
			let principalLine = UUID().uuidString.lowercased()
			let mirror = UUID().uuidString.lowercased()
			let loanName = accounts.first { $0.id == payment.loanAccountId }?.name
			var lines = [RegisterLine(
				id: principalLine, amount: -principal, payeeId: "to-\(payment.loanAccountId)", payeeName: loanName,
				categoryId: payment.principalCategoryId, categoryName: categoryName(payment.principalCategoryId),
				notes: nil, transferAccountId: payment.loanAccountId, counterpartId: mirror
			)]
			if payment.interest != 0 {
				lines.append(RegisterLine(
					id: UUID().uuidString.lowercased(), amount: -payment.interest, payeeId: lender, payeeName: lender.flatMap { payees[$0]?.name },
					categoryId: payment.interestCategoryId, categoryName: categoryName(payment.interestCategoryId),
					notes: nil, transferAccountId: nil, counterpartId: nil
				))
			}
			txns.append(Txn(id: parent, account: payment.fromAccountId, date: payment.date, amount: -payment.total, payee: lender, category: nil, notes: payment.notes, cleared: payment.cleared, reconciled: false, transfer: nil, counterpart: nil, lines: lines))
			txns.append(Txn(id: mirror, account: payment.loanAccountId, date: payment.date, amount: principal, payee: "to-\(payment.fromAccountId)", category: nil, notes: payment.notes, cleared: payment.cleared, reconciled: false, transfer: payment.fromAccountId, counterpart: principalLine))
		}
	}

	private func categoryName(_ id: String) -> String? {
		Self.categories[id] ?? created[id]
	}

	private func categoryName(_ id: String?) -> String? {
		id.flatMap(categoryName)
	}

	private func make(_ draft: TransactionDraft, id: String) throws -> Txn {
		if !draft.splits.isEmpty, draft.splits.reduce(0, { $0 + $1.amount }) != draft.amount {
			throw FfiError.Invalid(message: "The split lines add up to \(draft.splits.reduce(0) { $0 + $1.amount }), not \(draft.amount).")
		}
		var payee = draft.payeeId
		if payee == nil, let name = draft.payeeName {
			if let existing = payees.values.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
				payee = existing.id
			} else {
				let new = "payee-\(payees.count)"
				payees[new] = PayeeDetail(id: new, name: name, transferAccountId: nil, favorite: false, learnCategories: true, transactions: 0)
				payee = new
			}
		}
		let transfer = payee.flatMap { payees[$0]?.transferAccountId }
		return Txn(
			id: id, account: draft.accountId, date: draft.date, amount: draft.amount, payee: payee, category: draft.categoryId,
			notes: draft.notes, cleared: draft.cleared, reconciled: false, transfer: transfer, counterpart: nil,
			lines: draft.splits.map { line in
				RegisterLine(id: line.id ?? UUID().uuidString, amount: line.amount, payeeId: line.payeeId ?? payee, payeeName: (line.payeeId ?? payee).flatMap { payees[$0]?.name }, categoryId: line.categoryId, categoryName: line.categoryId.flatMap(categoryName), notes: line.notes, transferAccountId: line.payeeId.flatMap { payees[$0]?.transferAccountId }, counterpartId: nil)
			}
		)
	}
}
#endif
