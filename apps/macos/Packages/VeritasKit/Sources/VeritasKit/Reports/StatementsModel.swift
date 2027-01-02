import Foundation
import Observation
import VeritasCore

/// The four statements of R-REP-7 (ST-3).
public enum StatementKind: String, CaseIterable, Hashable, Sendable, Codable {
	case balanceSheet
	case incomeStatement
	case ownersEquity
	case cashFlow

	public var title: String {
		switch self {
		case .balanceSheet: "Balance sheet"
		case .incomeStatement: "Income statement"
		case .ownersEquity: "Owner's equity"
		case .cashFlow: "Cash flow"
		}
	}

	/// The heading on the statement itself.
	public var documentTitle: String {
		switch self {
		case .balanceSheet: "Balance sheet"
		case .incomeStatement: "Income statement"
		case .ownersEquity: "Statement of owner's equity"
		case .cashFlow: "Cash flow statement"
		}
	}

	/// The Export menu's item for this statement.
	public var exportTitle: String {
		switch self {
		case .balanceSheet: "Balance Sheet…"
		case .incomeStatement: "Income Statement…"
		case .ownersEquity: "Statement of Owner's Equity…"
		case .cashFlow: "Cash Flow Statement…"
		}
	}

	/// The balance sheet is a point in time; the others cover a period.
	public var isDated: Bool { self == .balanceSheet }
}

/// One row of a statement, as design/mockups/statement.html rules it.
public struct StatementLine: Identifiable, Hashable, Sendable {
	public enum Style: Hashable, Sendable {
		case section
		case group
		/// A balance carried in, flush left with no rule: opening equity.
		case balance
		case line
		case subtotal
		case total
		case grand
	}

	public let id: String
	public let title: String
	/// Headings have none.
	public let amount: Int64?
	public let style: Style
	/// A muted line under the title: a valued account's "Updated {date}" (VAL-5.3).
	public let caption: String?

	public init(id: String, title: String, amount: Int64? = nil, style: Style, caption: String? = nil) {
		self.id = id
		self.title = title
		self.amount = amount
		self.style = style
		self.caption = caption
	}
}

/// A statement ready to lay out on screen or paper: ST-3's header and its lines.
public struct StatementDocument: Hashable, Sendable {
	/// The footnote every statement carries, marked after its title.
	public static let footnote = "We built this from your own records. No accountant prepared, reviewed or audited it, so don't rely on it for legal, tax, lending or investment decisions."
	public static let footnoteMark = "*"

	public let kind: StatementKind
	/// `statementEntity()`'s name: the one the user set, else the budget's.
	public let entity: String
	/// "As of November 9, 2026, in USD", "June to November 2026, in USD".
	public let basis: String
	public let lines: [StatementLine]
	/// ST-4's `unexplained`, when it isn't zero. It is never a
	/// line in the column, only the notice below the statement.
	public let unexplained: Int64?

	public init(kind: StatementKind, entity: String, basis: String, lines: [StatementLine], unexplained: Int64? = nil) {
		self.kind = kind
		self.entity = entity
		self.basis = basis
		self.lines = lines
		self.unexplained = unexplained
	}

	public var title: String { kind.documentTitle }

	/// ST-4's notice: a positive `unexplained` means the lines fall short of
	/// closing equity, a negative one that they go over it.
	public func notice(format: MoneyFormat) -> String? {
		guard let unexplained else { return nil }
		let amount = format.currencyMagnitudeRoundedUp(unexplained)
		let direction = unexplained > 0 ? "short of" : "over"
		return "The lines above are \(amount) \(direction) closing equity. Budget › Check Budget for Problems… may turn up the cause."
	}

	/// "Household Balance sheet 2026-11-09.pdf".
	public func fileName(period: String) -> String {
		Self.fileName(entity, title, period)
	}

	/// "Household Statements 2026-07 to 2026-09.pdf": the four statements in one file.
	public static func setFileName(entity: String, period: String) -> String {
		fileName(entity, "Statements", period)
	}

	private static func fileName(_ entity: String, _ title: String, _ period: String) -> String {
		"\(entity) \(title) \(period).pdf".replacingOccurrences(of: "/", with: "-")
	}
}

/// The Statements screen (R-REP-7, design/mockups/statement.html): the
/// balance sheet as of a date, and the income statement, owner's equity and
/// cash flow statement for a period of whole months. Every figure is the
/// core's; this model only picks which lines show.
@MainActor
@Observable
public final class StatementsModel {
	public private(set) var kind: StatementKind = .balanceSheet
	/// `YYYY-MM-DD`.
	public private(set) var asOf: String
	public private(set) var span: SankeySpan = .month
	public private(set) var period: ReportPeriod
	public private(set) var entity: StatementEntity?
	public private(set) var balanceSheet: BalanceSheet?
	public private(set) var incomeStatement: IncomeStatement?
	public private(set) var ownersEquity: OwnersEquity?
	public private(set) var cashFlow: CashFlowColumn?
	public private(set) var failure: LoadFailure?

	@ObservationIgnored let workspace: WorkspaceModel
	@ObservationIgnored public let today: String
	@ObservationIgnored public let thisMonth: Month

	public init(workspace: WorkspaceModel, today: String? = nil) {
		self.workspace = workspace
		let today = today ?? WorkspaceModel.today()
		self.today = today
		let month = Month(date: today) ?? Month(year: 2026, month: 1)
		thisMonth = month
		asOf = today
		period = ReportPeriod(first: month, last: month)
	}

	public var format: MoneyFormat { workspace.format }

	public func show(_ kind: StatementKind) async {
		if self.kind != kind { failure = nil }
		self.kind = kind
		await load()
	}

	public private(set) var loadsInFlight = 0
	public var isLoading: Bool { loadsInFlight > 0 }

	public func load() async {
		loadsInFlight += 1
		defer { loadsInFlight -= 1 }
		switch kind {
		case .balanceSheet:
			let asOf = asOf
			await land { try await $0.balanceSheet(asOf: asOf) } show: { balanceSheet = $0 }
		case .incomeStatement:
			let period = period
			await land { try await $0.incomeStatement(first: period.first.firstDay, last: period.last.lastDay) } show: { incomeStatement = $0 }
		case .ownersEquity:
			let period = period
			await land { try await $0.ownersEquity(first: period.first.firstDay, last: period.last.lastDay) } show: { ownersEquity = $0 }
		case .cashFlow:
			let period = period
			await land { try await $0.cashFlowStatement(first: period.first.firstDay, last: period.last.lastDay) } show: { cashFlow = $0 }
		}
	}

	private struct Request: Equatable {
		let kind: StatementKind
		let asOf: String
		let period: ReportPeriod
	}

	private var request: Request { Request(kind: kind, asOf: asOf, period: period) }

	/// Only the answer to the statement and the dates still on show lands.
	private func land<Loaded: Sendable>(_ read: @escaping @Sendable (any BudgetSession) async throws -> Loaded, show: (Loaded) -> Void) async {
		let asked = request
		let answer = await workspace.attempt { session in
			(try await session.statementEntity(), try await read(session))
		}
		guard asked == request, let answer else { return }
		switch answer {
		case .success(let loaded):
			entity = loaded.0
			show(loaded.1)
			failure = nil
		case .failure(let error):
			failure = LoadFailure(error, loading: .statements, after: failure)
		}
	}

	// MARK: Period

	public func setAsOf(_ date: String) async {
		asOf = min(date, today)
		await load()
	}

	public func choose(_ span: SankeySpan) async {
		self.span = span
		period = span.period(containing: min(period.last, thisMonth), current: period)
		await load()
	}

	/// ST-13.1: Settings changed the fiscal year, so a Year or Quarter range
	/// moves to the one that holds its first month, and its title follows.
	public func fiscalYearChanged() async {
		guard span == .year || span == .quarter else { return }
		period = span.period(containing: period.first, current: period)
		await load()
	}

	public func setCustom(first: Month, last: Month) async {
		span = .custom
		period = ReportPeriod(first: first, last: last)
		await load()
	}

	public var canGoForward: Bool {
		kind.isDated ? asOf < today : period.last < thisMonth
	}

	/// The balance sheet steps to the end of the month before; periods step by their length.
	public func previous() async {
		if kind.isDated {
			guard let month = Month(date: asOf) else { return }
			asOf = month.adding(months: -1).lastDay
		} else {
			period = period.shifted(by: -step)
		}
		await load()
	}

	public func next() async {
		guard canGoForward else { return }
		if kind.isDated {
			guard let month = Month(date: asOf) else { return }
			let end = asOf == month.lastDay ? month.adding(months: 1).lastDay : month.lastDay
			asOf = min(end, today)
		} else {
			period = period.shifted(by: step)
		}
		await load()
	}

	private var step: Int { span == .year ? 12 : period.length }

	/// The toolbar's period button: "As of Nov 9, 2026", "Q4 2026", "June to November 2026".
	public var periodLabel: String {
		kind.isDated ? "As of \(Self.date(asOf, style: .abbreviated))" : span.title(of: period)
	}

	/// What a saved PDF is named after: the date or the months it covers.
	public var periodFileName: String {
		kind.isDated ? asOf : Self.fileName(period)
	}

	/// ST-3.2: the packet's layout and notes are kept under the statement year
	/// of the range's own last day, never clamped to today, so the key holds
	/// as time passes.
	public var packetYear: Int {
		DatePreferences.statementYear(of: period.last.lastDay)
	}

	/// The same key for the statement on show; a balance sheet uses its as-of date.
	public var statementYear: Int {
		DatePreferences.statementYear(of: kind.isDated ? asOf : period.last.lastDay)
	}

	/// The last day a set of statements covers: the months' last day, or today if sooner.
	public var effectiveEnd: String {
		min(period.last.lastDay, today)
	}

	public var setFirstDay: String { period.first.firstDay }

	public var setPeriodTitle: String { period.title }

	/// The months the four-statement PDF covers, as its file name gives them.
	public var setFileName: String? {
		entity.map { StatementDocument.setFileName(entity: $0.name, period: Self.fileName(period)) }
	}

	private static func fileName(_ period: ReportPeriod) -> String {
		period.first == period.last ? String(period.first.firstDay.prefix(7)) : "\(period.first.firstDay.prefix(7)) to \(period.last.firstDay.prefix(7))"
	}

	// MARK: Document

	/// The statement on show, or `nil` until it has loaded.
	public var document: StatementDocument? {
		let lines: [StatementLine]? = switch kind {
		case .balanceSheet: balanceSheet.map(Self.lines)
		case .incomeStatement: incomeStatement.map(Self.lines)
		case .ownersEquity: ownersEquity.map(Self.lines)
		case .cashFlow: cashFlow.map(Self.lines)
		}
		guard let lines, let entity else { return nil }
		let unexplained = kind == .ownersEquity ? ownersEquity.flatMap(Self.unexplained) : nil
		return StatementDocument(kind: kind, entity: entity.name, basis: basis(kind, asOf: asOf, period: period), lines: lines, unexplained: unexplained)
	}

	/// The four statements for the chosen months in one file, in the order
	/// they build on each other: the income statement, owner's equity, the
	/// balance sheet and the cash flow statement. All four end on the same
	/// day, the months' last day or today if sooner, so closing equity meets
	/// the balance sheet's net worth (ST-3). `nil` if any read fails.
	public func statementSet() async -> [StatementDocument]? {
		let period = period
		let first = period.first.firstDay
		let end = min(period.last.lastDay, today)
		guard let entity = await workspace.report({ try await $0.statementEntity() }),
			let income = await workspace.report({ try await $0.incomeStatement(first: first, last: end) }),
			let equity = await workspace.report({ try await $0.ownersEquity(first: first, last: end) }),
			let sheet = await workspace.report({ try await $0.balanceSheet(asOf: end) }),
			let flow = await workspace.report({ try await $0.cashFlowStatement(first: first, last: end) })
		else { return nil }
		let range = end == period.last.lastDay ? nil : "\(Self.date(first, style: .wide)) to \(Self.date(end, style: .wide))"
		func document(_ kind: StatementKind, _ lines: [StatementLine], unexplained: Int64? = nil) -> StatementDocument {
			StatementDocument(kind: kind, entity: entity.name, basis: basis(kind, asOf: end, period: period, range: range), lines: lines, unexplained: unexplained)
		}
		return [
			document(.incomeStatement, Self.lines(income)),
			document(.ownersEquity, Self.lines(equity), unexplained: Self.unexplained(equity)),
			document(.balanceSheet, Self.lines(sheet)),
			document(.cashFlow, Self.lines(flow))
		]
	}

	private static func unexplained(_ equity: OwnersEquity) -> Int64? {
		equity.unexplained == 0 ? nil : equity.unexplained
	}

	/// `range` stands in for the months' title when a period stops short of its last day.
	private func basis(_ kind: StatementKind, asOf: String, period: ReportPeriod, range: String? = nil) -> String {
		let when = kind.isDated ? "As of \(Self.date(asOf, style: .wide))" : range ?? period.title
		guard let code = workspace.overview?.currencyCode else { return when }
		return "\(when), in \(code)"
	}

	nonisolated static func date(_ text: String, style: Date.FormatStyle.Symbol.Month) -> String {
		guard DatePreferences.format == .system else { return DatePreferences.text(civil: text) }
		guard let date = CivilDate.date(text) else { return text }
		return date.formatted(.dateTime.month(style).day().year())
	}

	/// ST-3 and ST-2: assets and liabilities by account group, each as the
	/// core totals them, and the accounts in no group under "Other accounts"
	/// or "Other liabilities", so none sits outside a heading. A budget with no
	/// groups arrives with ST-9.2's type headings instead. A section's subtotal
	/// shows when it has more than one account.
	nonisolated static func lines(_ sheet: BalanceSheet) -> [StatementLine] {
		func side(_ id: String, _ title: String, _ sections: [SheetSection], ungrouped: String, total: Int64, totalTitle: String) -> [StatementLine] {
			var lines = [StatementLine(id: id, title: title, style: .section)]
			for section in sections {
				let group = section.groupId ?? "none"
				let name = section.groupName ?? ungrouped
				lines.append(StatementLine(id: "\(id).group.\(group)", title: name, style: .group))
				for account in section.accounts {
					lines.append(StatementLine(id: "account.\(account.accountId)", title: accountTitle(account), amount: account.amount, style: .line, caption: account.updatedCaption ?? account.unpaidInterestCaption))
				}
				if section.accounts.count > 1 {
					lines.append(StatementLine(id: "\(id).subtotal.\(group)", title: "Total \(lowercasedFirstWord(name))", amount: section.total, style: .subtotal))
				}
			}
			lines.append(StatementLine(id: "\(id).total", title: totalTitle, amount: total, style: .total))
			return lines
		}
		return side("assets", "Assets", sheet.assets, ungrouped: "Other accounts", total: sheet.totalAssets, totalTitle: "Total assets")
			+ side("liabilities", "Liabilities", sheet.liabilities, ungrouped: "Other liabilities", total: sheet.totalLiabilities, totalTitle: "Total liabilities")
			+ [StatementLine(id: "netWorth", title: "Net worth", amount: sheet.netWorth, style: .grand)]
	}

	nonisolated static func accountTitle(_ account: SheetAccount) -> String {
		if account.deleted { return "\(account.name) (deleted)" }
		if account.closed { return "\(account.name) (closed)" }
		return account.name
	}

	/// "Total cash" for the group Cash, but "Total HSA" stays as written.
	nonisolated static func lowercasedFirstWord(_ name: String) -> String {
		let first = name.prefix { !$0.isWhitespace }
		guard first.count > 1, first != first.uppercased() else { return name }
		return name.prefix(1).lowercased() + name.dropFirst()
	}

	/// ST-3's income statement: revenue and expenses by category group then
	/// category, as the core groups them, and Net income, which is Net Profit (ST-1).
	nonisolated static func lines(_ statement: IncomeStatement) -> [StatementLine] {
		func section(_ id: String, _ title: String, _ groups: [StatementGroup], ungrouped: [StatementLine] = [], total: ReportLine, totalTitle: String) -> [StatementLine] {
			var lines = [StatementLine(id: id, title: title, style: .section)]
			for group in groups {
				if let name = group.groupName {
					lines.append(StatementLine(id: "\(id).group.\(group.groupId ?? "none")", title: name, style: .group))
				}
				for category in group.categories {
					lines.append(StatementLine(
						id: "\(id).category.\(category.categoryId ?? "uncategorized")",
						title: ReportWords.category(category.name, labels: category.labels),
						amount: category.total,
						style: .line
					))
				}
			}
			lines += ungrouped
			lines.append(StatementLine(id: "\(id).total", title: totalTitle, amount: total.total, style: .total))
			return lines
		}
		let added = statement.addedInterest.total
		let addedInterest = added == 0 ? [] : [StatementLine(id: "expenses.addedInterest", title: ReportWords.addedInterest, amount: added, style: .line)]
		return section("revenue", "Revenue", statement.revenue, total: statement.totalRevenue, totalTitle: "Total revenue")
			+ section("expenses", "Expenses", statement.expenses, ungrouped: addedInterest, total: statement.totalExpenses, totalTitle: "Total expenses")
			+ [StatementLine(id: "netIncome", title: "Net income", amount: statement.netIncome.total, style: .grand)]
	}

	/// VAL-5.4 and ST-1.6: an owner's equity line lists its rows. Opening and
	/// closing equity are balances, so they don't drill.
	public func drilldown(_ line: StatementLine) -> DrilldownModel? {
		guard kind == .ownersEquity, let equityLine = Self.equityLines[line.id] else { return nil }
		let drill = ReportDrill.ownersEquity(first: period.first.firstDay, last: period.last.lastDay, line: equityLine)
		return DrilldownModel(workspace: workspace, title: line.title, drill: drill)
	}

	/// The ids of the lines `drilldown` opens.
	public var drillableLines: Set<String> {
		kind == .ownersEquity ? Set(Self.equityLines.keys) : []
	}

	private nonisolated static let equityLines: [String: EquityLine] = [
		"netIncome": .netIncome, "capitalizedTransfers": .capitalizedTransfers, "startingBalances": .startingBalances,
		"reconciliationAdjustments": .reconciliationAdjustments, "revaluations": .revaluations,
		"offBudgetInterest": .offBudgetInterest, "loanEntries": .loanEntries,
		"unpairedTransfers": .unpairedTransfers, "inTransit": .inTransit
	]

	/// ST-4: opening equity, the nine reconciling lines and closing equity.
	/// Net income and the capitalized transfers line always show; the other
	/// seven only when they aren't zero. Closing equity is the core's, so when
	/// `unexplained` isn't zero the column doesn't add up and the notice says so.
	nonisolated static func lines(_ equity: OwnersEquity) -> [StatementLine] {
		let optional: [(String, String, ReportLine)] = [
			("startingBalances", "Starting balances", equity.startingBalances),
			("reconciliationAdjustments", "Reconciliation adjustments", equity.reconciliationAdjustments),
			("revaluations", "Changes in asset value", equity.revaluations),
			("offBudgetInterest", "Interest earned off budget", equity.offBudgetInterest),
			("loanEntries", "Other changes in loan balances", equity.loanEntries),
			("unpairedTransfers", "Transfers that don't pair up", equity.unpairedTransfers),
			("inTransit", "Transfers in transit", equity.inTransit)
		]
		var lines = [
			StatementLine(id: "opening", title: "Opening equity", amount: equity.opening, style: .balance),
			StatementLine(id: "netIncome", title: "Net income", amount: equity.netIncome.total, style: .line),
			StatementLine(id: "capitalizedTransfers", title: "Off-budget assets bought (in expenses above)", amount: equity.capitalizedTransfers.total, style: .line)
		]
		lines += optional.filter { $0.2.total != 0 }.map { StatementLine(id: $0.0, title: $0.1, amount: $0.2.total, style: .line) }
		lines.append(StatementLine(id: "closing", title: "Closing equity", amount: equity.closing, style: .grand))
		return lines
	}

	/// ST-6 in its sections, with ST-10.7's rule for which lines show: the
	/// review and other lines only when they aren't zero, and Change in budget
	/// cash from operations only with Unreviewed transfers. Signs are the core's.
	nonisolated static func lines(_ flow: CashFlowColumn) -> [StatementLine] {
		var lines = [
			StatementLine(id: "opening.section", title: "Opening", style: .section),
			StatementLine(id: "opening", title: "Budget accounts balance", amount: flow.opening, style: .line),
			StatementLine(id: "operating", title: "Operating", style: .section),
			StatementLine(id: "netProfit", title: "Net profit", amount: flow.netProfit.total, style: .line)
		]
		if flow.addedInterest.total != 0 {
			lines.append(StatementLine(id: "addedInterest", title: ReportWords.addBackInterest, amount: flow.addedInterest.total, style: .line))
		}
		lines += [
			StatementLine(id: "financing", title: "Financing", style: .section),
			StatementLine(id: "debtPaydown", title: "Debt paydown", amount: flow.debtPaydown.total, style: .line),
			StatementLine(id: "saving", title: "Saving and investing", style: .section),
			StatementLine(id: "savings", title: "Savings contributions", amount: flow.savings.total, style: .line),
			StatementLine(id: "netCashFlow", title: "Net cash flow", amount: flow.netCashFlow.total, style: .total)
		]
		if flow.unreviewedTransfers.total != 0 {
			lines += [
				StatementLine(id: "review", title: "Review", style: .section),
				StatementLine(id: "unreviewed", title: "Unreviewed transfers", amount: flow.unreviewedTransfers.total, style: .line),
				StatementLine(id: "operations", title: "Change in budget cash from operations", amount: flow.changeFromOperations, style: .total)
			]
		}
		let other = [
			("inTransit", "Transfers in transit between budget accounts", flow.inTransit),
			("startingBalances", "Starting balances in budget accounts", flow.startingBalances),
			("reconciliationAdjustments", "Reconciliation adjustments in budget accounts", flow.reconciliationAdjustments)
		].filter { $0.2.total != 0 }
		if !other.isEmpty {
			lines.append(StatementLine(id: "other", title: "Other", style: .section))
			lines += other.map { StatementLine(id: $0.0, title: $0.1, amount: $0.2.total, style: .line) }
		}
		lines += [
			StatementLine(id: "closing.section", title: "Closing", style: .section),
			StatementLine(id: "closing", title: "Budget accounts balance", amount: flow.closing, style: .grand)
		]
		return lines
	}
}
