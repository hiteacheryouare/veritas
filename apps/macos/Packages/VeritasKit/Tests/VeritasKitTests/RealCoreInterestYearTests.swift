import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// Half a year of a household's interest through the app's own models and the
/// real core: every page shows the same money after each answer, after
/// quitting with a month waiting, and after a trip through Actual.
@MainActor
struct RealCoreInterestYearTests {
	private typealias Interest = RealCoreInterestTests

	private struct Row {
		enum What { case opening, savingsInterest, addedInterest, payment, bank }
		let date: String
		let account: String
		let amount: Int64
		let what: What
	}

	/// What the household did, kept apart from the core. Its interest is
	/// worked out here a day at a time.
	private struct Ledger {
		var rows: [Row] = []

		func balance(_ account: String, on day: String) -> Int64 {
			rows.lazy.filter { $0.account == account && $0.date <= day }.map(\.amount).reduce(0, +)
		}

		func total(_ what: Row.What, _ days: ClosedRange<String>) -> Int64 {
			rows.lazy.filter { $0.what == what && days.contains($0.date) }.map(\.amount).reduce(0, +)
		}

		func savingsMonth(_ month: Int32) -> Int64 {
			var built = 0.0
			for day in Self.days(month) {
				let apy = day < "2025-03-16" ? 0.044 : 0.04
				built += (Double(balance(savings, on: day)) + built) * (pow(1 + apy, 1 / 365) - 1)
			}
			return Int64(built.rounded())
		}

		/// Nobody has paid, so only what was borrowed is charged.
		func studyMonth(_ month: Int32) -> Int64 {
			Int64((Double(Self.days(month).count) * 1_200_000 * 0.068 / 365.25).rounded())
		}

		static func days(_ month: Int32) -> [String] {
			(1...[31, 28, 31, 30, 31, 30, 31][Int(month) - 1]).map { String(format: "2025-%02d-%02d", month, $0) }
		}
	}

	private nonisolated static let everyday = "Everyday", savings = "Rainy day", study = "Study loan"
	private static let household = NewBudget(name: "Household", currencyCode: "USD", numberStyle: .commaDot, accounts: [], hasRetirementPlan: false, hasHealthSavingsAccount: false)

	private nonisolated static func end(_ month: Int32) -> String { Ledger.days(month).last! }

	private static func ids(_ workspace: WorkspaceModel) async throws -> [String: String] {
		let list = try #require(await workspace.report { try await $0.accounts() })
		return Dictionary(uniqueKeysWithValues: list.accounts.map { ($0.name, $0.id) })
	}

	/// The app looks for interest to add when a budget opens and every few minutes after.
	private static func lookForInterest(_ workspace: WorkspaceModel) async throws {
		_ = try await workspace.quietly { try await $0.maintainAddingInterest() }
		// The first may still be the last pinned day's.
		await workspace.refresh()
		await workspace.refresh()
	}

	/// Every page that shows this money, against the ledger.
	private static func agrees(_ workspace: WorkspaceModel, _ ledger: Ledger, today: String, waiting: [Int32], _ when: String) async throws {
		let names = [everyday, savings, study]
		let expected = Dictionary(uniqueKeysWithValues: names.map { ($0, ledger.balance($0, on: today)) })
		let netWorth = expected.values.reduce(0, +)
		let ids = try await ids(workspace)

		let accounts = AccountsModel(workspace: workspace)
		await accounts.load()
		let listed = try #require(accounts.list)
		#expect(Dictionary(uniqueKeysWithValues: listed.accounts.map { ($0.name, $0.total) }) == expected, "\(when): Accounts")
		// Another refresh may still be reading the real day's figures.
		for _ in 0..<5 where workspace.interest?.waiting != UInt32(waiting.count) { await workspace.refresh() }
		let sidebar = try #require(workspace.overview)
		#expect(Dictionary(uniqueKeysWithValues: sidebar.accounts.map { ($0.name, $0.balance) }) == expected, "\(when): the sidebar")
		#expect(workspace.interest?.waiting == UInt32(waiting.count), "\(when): the sidebar's count")
		#expect(await Interest.page(workspace, try #require(ids[savings])).waiting.map(\.end) == waiting.map(end), "\(when): what waits on the page")
		#expect(await Interest.page(workspace, try #require(ids[study])).loan?.owed == -ledger.balance(study, on: today), "\(when): owed")

		let month = try #require(Month(date: today)), january = Month(year: 2025, month: 1)
		let first = january.firstDay
		let earned = ledger.total(.savingsInterest, first...today), added = -ledger.total(.addedInterest, first...today)
		let net = earned - added + ledger.total(.bank, first...today)

		let statements = StatementsModel(workspace: workspace, today: today)
		await statements.load()
		#expect(statements.balanceSheet?.netWorth == netWorth, "\(when): Balance sheet")
		await statements.setCustom(first: january, last: month)
		await statements.show(.incomeStatement)
		let income = try #require(statements.incomeStatement)
		#expect(income.totalRevenue.total == earned, "\(when): Income statement's income")
		#expect(income.addedInterest.total == added, "\(when): Income statement's added interest")
		#expect(income.netIncome.total == net, "\(when): Income statement's net income")
		await statements.show(.ownersEquity)
		let equity = try #require(statements.ownersEquity)
		#expect(equity.netIncome.total == net, "\(when): Owner's equity")
		#expect(equity.closing == netWorth, "\(when): Owner's equity closes on the net worth")
		#expect(equity.revaluations.total == 0, "\(when): none of it is a change in value")

		let profit = NetProfitModel(workspace: workspace, thisMonth: month)
		await profit.setCustom(first: january, last: month)
		let report = try #require(profit.report)
		#expect(report.total.income.total == earned, "\(when): Net profit's income")
		#expect(report.total.addedInterest.total == added, "\(when): Net profit's added interest")
		#expect(report.total.netProfit.total == net, "\(when): Net profit")
		for column in report.months {
			let days = column.first...column.last
			#expect(column.netProfit.total == [.savingsInterest, .addedInterest, .bank].map { ledger.total($0, days) }.reduce(0, +), "\(when): Net profit in \(column.first)")
		}

		let tax = TaxSummaryModel(workspace: workspace, thisYear: 2025)
		await tax.load()
		let summary = try #require(tax.summary)
		#expect(summary.buckets.first { $0.bucket == .interestIncome }?.total ?? 0 == earned, "\(when): Tax summary")
		#expect(summary.waitingInterest.map(\.date) == waiting.map(end), "\(when): what Tax summary says waits")

		let forecast = ForecastModel(workspace: workspace, today: { today })
		await forecast.load()
		let start = try #require(forecast.forecast)
		#expect(start.netWorthToday == netWorth, "\(when): Forecast")
		#expect(Dictionary(uniqueKeysWithValues: start.accountsToday.map { ($0.name, $0.balance) }) == expected, "\(when): where Forecast starts")
	}

	private static func bankFile(_ lines: [(date: String, kind: String, amount: String, name: String)]) -> Data {
		let rows = lines.map { line in
			let day = line.date.replacing("-", with: "")
			return "<STMTTRN><TRNTYPE>\(line.kind)<DTPOSTED>\(day)<TRNAMT>\(line.amount)<FITID>\(day)\(line.kind)<NAME>\(line.name)</STMTTRN>"
		}
		return Data("""
		OFXHEADER:100
		DATA:OFXSGML
		VERSION:102
		SECURITY:NONE
		ENCODING:USASCII
		CHARSET:1252
		COMPRESSION:NONE
		OLDFILEUID:NONE
		NEWFILEUID:NONE

		<OFX><BANKMSGSRSV1><STMTTRNRS><STMTRS><CURDEF>USD<BANKACCTFROM><BANKID>1<ACCTID>2<ACCTTYPE>SAVINGS</BANKACCTFROM><BANKTRANLIST>
		\(rows.joined(separator: "\n"))
		</BANKTRANLIST></STMTRS></STMTTRNRS></BANKMSGSRSV1></OFX>
		""".utf8)
	}

	private nonisolated static func dollars(_ cents: Int64) -> String { String(format: "%lld.%02lld", cents / 100, cents % 100) }

	@Test func halfAYearOfInterestAgreesOnEveryPageThroughQuittingAndActual() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			var ledger = Ledger()

			try await Interest.on("2025-01-01") {
				await workspace.createBudget(Self.household)
				try #require(workspace.phase == .open, "\(String(describing: workspace.alert))")
				let accounts = AccountsModel(workspace: workspace)
				await accounts.load()
				try #require(await accounts.create(name: Self.everyday, kind: .checking, startingBalance: 2_000_000))
				try #require(await accounts.create(name: Self.savings, kind: .savings, startingBalance: 1_000_000))
				try #require(await accounts.create(name: Self.study, kind: .studentLoan, startingBalance: 1_200_000))
				let ids = try await Self.ids(workspace)
				for (account, amount) in [(Self.everyday, 2_000_000), (Self.savings, 1_000_000), (Self.study, -1_200_000)] as [(String, Int64)] {
					ledger.rows.append(Row(date: "2025-01-01", account: account, amount: amount, what: .opening))
				}
				try await Interest.turnOn(workspace, try #require(ids[Self.savings]), lastArrived: "2024-12-31")
				let loan = LoanDetailsModel(workspace: workspace, accountID: try #require(ids[Self.study]), accountName: Self.study, opening: .notPaying)
				await loan.load()
				loan.rateText = "6.80"
				loan.notPayingSince = try #require(CivilDate.date("2025-01-01"))
				try #require(await loan.save(), "\(loan.problem ?? "")")
				try await Self.agrees(workspace, ledger, today: "2025-01-01", waiting: [], "the day it starts")
			}
			let ids = try await Self.ids(workspace)
			let (savings, study, everyday) = (try #require(ids[Self.savings]), try #require(ids[Self.study]), try #require(ids[Self.everyday]))

			func addStudyInterest(_ month: Int32) {
				ledger.rows.append(Row(date: Self.end(month), account: Self.study, amount: -ledger.studyMonth(month), what: .addedInterest))
			}
			func earn(_ month: Int32, _ amount: Int64, on date: String? = nil) {
				ledger.rows.append(Row(date: date ?? Self.end(month), account: Self.savings, amount: amount, what: .savingsInterest))
			}

			try await Interest.on("2025-02-02") {
				try await Self.lookForInterest(workspace)
				addStudyInterest(1)
				try await Self.agrees(workspace, ledger, today: "2025-02-02", waiting: [1], "January waits")
				let page = await Interest.page(workspace, savings)
				let entry = try #require(page.waiting.first)
				#expect(entry.amount == ledger.savingsMonth(1))
				try #require(await page.answers.add(entry) != nil)
				let waited = ledger
				earn(1, entry.amount)
				try await Self.agrees(workspace, ledger, today: "2025-02-02", waiting: [], "January added")
				await workspace.undo()
				try await Self.agrees(workspace, waited, today: "2025-02-02", waiting: [1], "January undone")
				await workspace.redo()
				try await Self.agrees(workspace, ledger, today: "2025-02-02", waiting: [], "January redone")
			}

			try await Interest.on("2025-03-02") {
				try await Self.lookForInterest(workspace)
				addStudyInterest(2)
				let page = await Interest.page(workspace, savings)
				let entry = try #require(page.waiting.first)
				#expect(entry.amount == ledger.savingsMonth(2))
				try #require(await page.answers.add(entry, amount: 3_210, on: "2025-03-01") != nil)
				earn(2, 3_210, on: "2025-03-01")
				try await Self.agrees(workspace, ledger, today: "2025-03-02", waiting: [], "February's own figure")
			}

			try await Interest.on("2025-03-16") {
				let rates = InterestRatesModel(workspace: workspace, accountID: savings, accountName: Self.savings, isLoan: false, canForgive: false)
				await rates.load()
				let editor = rates.editor()
				editor.rateText = "4.00"
				try #require(await editor.save(), "\(editor.problem ?? "")")
			}

			try await Interest.on("2025-04-03") {
				try await Self.lookForInterest(workspace)
				addStudyInterest(3)
				try await Self.agrees(workspace, ledger, today: "2025-04-03", waiting: [3], "March waits")
				let banks = ledger.savingsMonth(3) + 4
				let file = Self.bankFile([
					(date: "2025-03-12", kind: "CREDIT", amount: "250.00", name: "DEPOSIT"),
					(date: "2025-03-31", kind: "INT", amount: Self.dollars(banks), name: "INTEREST PAID"),
				])
				let model = ImportTransactionsModel(workspace: workspace, file: file, fileName: "march.ofx", accountID: savings, accountName: Self.savings)
				await model.load()
				let line = try #require(model.preview?.rows.first { $0.interest != nil }, "\(model.problem ?? "no interest line found")")
				#expect(model.waitingInterest(for: line)?.end == Self.end(3))
				#expect(try #require(line.interest).asks == false)
				try #require(await model.apply(), "\(model.problem ?? "")")
				ledger.rows.append(Row(date: "2025-03-12", account: Self.savings, amount: 25_000, what: .bank))
				earn(3, banks)
				try await Self.agrees(workspace, ledger, today: "2025-04-03", waiting: [], "the bank's March")

				let again = ImportTransactionsModel(workspace: workspace, file: file, fileName: "march.ofx", accountID: savings, accountName: Self.savings)
				await again.load()
				#expect(again.alreadyImportedCount == 2 && again.addCount == 0 && again.interestCount == 0, "the same file adds nothing")
			}

			try await Interest.on("2025-05-03") {
				try await Self.lookForInterest(workspace)
				addStudyInterest(4)
				let page = await Interest.page(workspace, savings)
				let entry = try #require(page.waiting.first)
				#expect(entry.amount == ledger.savingsMonth(4), "the deposit and the new rate are both in it")
				try #require(await page.answers.skip(entry))
				try await Self.agrees(workspace, ledger, today: "2025-05-03", waiting: [], "April skipped")
			}

			let document = try budget.document
			try await Interest.on("2025-06-02") {
				try await Self.lookForInterest(workspace)
				addStudyInterest(5)
				try await Self.agrees(workspace, ledger, today: "2025-06-02", waiting: [5], "May waits")
				await workspace.closeBudget()
			}

			// The app was shut for all of June.
			try await Interest.on("2025-07-02") {
				await workspace.openDocument(document)
				try #require(workspace.phase == .open, "\(String(describing: workspace.alert))")
				try await Self.lookForInterest(workspace)
				addStudyInterest(6)
				try await Self.agrees(workspace, ledger, today: "2025-07-02", waiting: [5, 6], "opened again")
				let page = await Interest.page(workspace, savings)
				let may = ledger.savingsMonth(5)
				earn(5, may)
				let june = ledger.savingsMonth(6)
				earn(6, june)
				#expect(page.waiting.map(\.amount) == [may, june])
				let count = try #require(page.canAddAll)
				#expect(count.entries == 2 && count.months == 2)
				try #require(await page.answers.addAll(in: savings, count: count) != nil)
				try await Self.agrees(workspace, ledger, today: "2025-07-02", waiting: [], "May and June added")
			}

			// Paying again adds the nine days since June, so none of the first payment is interest twice.
			try await Interest.on("2025-07-10") {
				let details = LoanDetailsModel(workspace: workspace, accountID: study, accountName: Self.study, opening: .payingAgain(date: "2025-07-10"))
				await details.load()
				let nineDays = Int64((9 * 1_200_000 * 0.068 / 365.25).rounded())
				#expect(details.preview?.adds?.total == nineDays && details.preview?.adds?.last == "2025-07-09")
				try #require(await details.save(), "\(details.problem ?? "")")
				ledger.rows.append(Row(date: "2025-07-09", account: Self.study, amount: -nineDays, what: .addedInterest))
				let pay = MoveMoneyModel(workspace: workspace, fromID: everyday)
				await pay.load()
				pay.toID = study
				pay.typeAmount("300.00")
				await pay.refreshPreview()
				#expect(pay.previewedInterest == 0 && pay.loan?.principal == 30_000)
				pay.principalCategoryID = try await Self.debtEnvelope(workspace)
				await pay.refreshPreview()
				try #require(await pay.save(), "\(pay.problem ?? "")")
				ledger.rows.append(Row(date: "2025-07-10", account: Self.everyday, amount: -30_000, what: .payment))
				ledger.rows.append(Row(date: "2025-07-10", account: Self.study, amount: 30_000, what: .payment))
				try await Self.lookForInterest(workspace)
				try await Self.agrees(workspace, ledger, today: "2025-07-10", waiting: [], "the first payment")

				let zip = budget.budgets.appending(path: "Household.zip")
				await workspace.exportActualZip(to: zip)
				#expect(workspace.alert == nil)
				await workspace.closeBudget()
				await workspace.importActualZip(zip)
				try #require(workspace.phase == .open, "\(String(describing: workspace.alert))")
				#expect(try budget.document != document)
				try await Self.lookForInterest(workspace)
				try await Self.agrees(workspace, ledger, today: "2025-07-10", waiting: [], "back from Actual")
			}
		}
	}

	private static func debtEnvelope(_ workspace: WorkspaceModel) async throws -> String {
		guard case .one(let id) = try #require(await workspace.report { try await $0.kindTarget(.debtPrincipal) }) else {
			throw CancellationError()
		}
		return id
	}
}
