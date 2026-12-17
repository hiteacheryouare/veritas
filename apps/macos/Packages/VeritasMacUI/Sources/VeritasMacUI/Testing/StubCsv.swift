#if DEBUG
import Foundation
import VeritasCore

/// What the stub says a CSV from another app would do, so a UI test can map,
/// choose accounts and categories, import and link a transfer without a file
/// panel. The numbers follow the core's rules for what stays on a row.
final class StubCsv: @unchecked Sendable {
	static let fileName = "everything.csv"

	private struct Row {
		let account: Int
		let date: String
		let payee: String
		let amount: Int64
		let category: String
	}

	private static let accounts = ["Checking", "Joint Savings"]
	private static let columns = ["Date", "Description", "Amount", "Category", "Account"]
	private static let rows = [
		Row(account: 0, date: "2026-11-26", payee: "Corner Cafe", amount: -450, category: "Dining"),
		Row(account: 0, date: "2026-11-27", payee: "Fernwood Market", amount: -1_500, category: "Dining"),
		Row(account: 0, date: "2026-11-28", payee: "To savings", amount: -30_000, category: ""),
		Row(account: 1, date: "2026-11-28", payee: "From checking", amount: 30_000, category: ""),
		Row(account: 1, date: "2026-11-29", payee: "Interest", amount: 125, category: "Interest")
	]

	private let lock = NSLock()
	private var saved: [CsvSavedMapping] = []

	private static var proposed: CsvMapping {
		CsvMapping(
			delimiter: .comma, hasHeader: true, skipFirst: 0, skipLast: 0, roles: [.date, .payee, .amount, .category, .account],
			dateFormat: .yearMonthDay, decimalMark: .automatic, reverseSigns: false, tagSeparator: .comma, preset: nil
		)
	}

	func mapper(_ request: CsvMapperRequest) -> CsvMapperView {
		let mapping = request.mapping ?? Self.proposed
		var problems: [CsvProblem] = []
		if !mapping.roles.contains(.date) { problems.append(.noDate) }
		if !mapping.roles.contains(.amount) { problems.append(.noAmount) }
		if !mapping.roles.contains(.account) { problems.append(.noAccount) }
		if mapping.dateFormat == nil { problems.append(.noDateFormat) }
		return CsvMapperView(
			needsDelimiter: false, rawLines: [], mapping: mapping, columns: Self.columns,
			sampleCells: Self.rows.prefix(3).map { [$0.date, $0.payee, "\($0.amount)", $0.category, Self.accounts[$0.account]] },
			records: UInt32(Self.rows.count), proposal: request.mapping == nil ? .generic : .none, preset: nil, expectedMismatch: nil,
			savedMatches: [], problems: problems,
			date: CsvDatePreview(
				candidates: [.yearMonthDay], proof: mapping.dateFormat.map { .proven(format: $0) } ?? .unknown, samples: []
			),
			sample: Self.rows.enumerated().map { index, row in
				CsvSampleRow(
					number: UInt32(index + 2), date: row.date, amount: row.amount, payee: row.payee, notes: nil,
					category: row.category.isEmpty ? nil : row.category, account: Self.accounts[row.account]
				)
			},
			unreadable: 0, refusalSamples: [],
			moneyIn: Self.rows.filter { $0.amount > 0 }.reduce(0) { $0 + $1.amount },
			moneyOut: Self.rows.filter { $0.amount < 0 }.reduce(0) { $0 - $1.amount },
			notices: UserDefaults.standard.bool(forKey: "VeritasStubYnabRegister") ? [.ynabRegister] : [], balance: nil, tagSamples: [], chooseDecimalMark: false, ready: problems.isEmpty
		)
	}

	private func isOffBudget(_ choice: CsvAccountChoice) -> Bool {
		if case .create(_, let kind) = choice { kind.group == .investments || kind.group == .loans } else { false }
	}

	private func isImported(_ choice: CsvAccountChoice) -> Bool {
		if case .leaveOut = choice { false } else { true }
	}

	func preview(_ request: CsvImportRequest) -> CsvImportPreview {
		let choices = Self.accounts.indices.map { request.accounts.indices.contains($0) ? request.accounts[$0] : .leaveOut }
		let assigned = Set(request.categories.compactMap { entry -> String? in
			if case .uncategorized = entry.choice { nil } else { entry.text }
		})
		func rows(_ account: Int) -> [Row] { Self.rows.filter { $0.account == account } }

		let accountLines = Self.accounts.indices.map { index -> CsvAccountLine in
			let mine = rows(index)
			let categorized = mine.filter { assigned.contains($0.category) }.count
			return CsvAccountLine(
				label: Self.accounts[index], name: Self.accounts[index], rows: UInt32(mine.count),
				moneyIn: mine.filter { $0.amount > 0 }.reduce(0) { $0 + $1.amount },
				moneyOut: mine.filter { $0.amount < 0 }.reduce(0) { $0 - $1.amount },
				proposed: index == 0 ? CsvAccountProposal(accountId: "checking", name: "Checking") : nil,
				categorizedRows: UInt32(categorized), categoriesLeftOff: isOffBudget(choices[index]) ? UInt32(categorized) : 0
			)
		}

		var categoryLines: [CsvCategoryLine] = []
		for text in ["Dining", "Interest"] {
			let mine = Self.rows.filter { $0.category == text }
			let on = mine.filter { isImported(choices[$0.account]) && !isOffBudget(choices[$0.account]) }.count
			let off = mine.filter { isOffBudget(choices[$0.account]) }.count
			categoryLines.append(CsvCategoryLine(
				text: text, rows: UInt32(mine.count), moneyIn: mine.filter { $0.amount > 0 }.reduce(0) { $0 + $1.amount },
				moneyOut: mine.filter { $0.amount < 0 }.reduce(0) { $0 - $1.amount }, parent: nil,
				proposed: text == "Dining" ? CsvCategoryProposal(categoryId: "dining", categoryName: "Dining", groupName: "Food") : nil,
				onBudgetRows: UInt32(on), offBudgetRows: UInt32(off)
			))
		}

		let importedRows = Self.rows.filter { isImported(choices[$0.account]) }
		let leftOutRows = Self.rows.count - importedRows.count
		var losses: [String] = []
		if leftOutRows > 0 {
			losses.append(leftOutRows == 1
				? "1 row belongs to an account you chose not to import and was left out."
				: "\(leftOutRows) rows belong to accounts you chose not to import and were left out.")
		}
		let created = request.categories.filter { entry in
			guard case .create = entry.choice, let line = categoryLines.first(where: { $0.text == entry.text }) else { return false }
			return line.onBudgetRows > 0
		}.count
		if created > 0 { losses.append(created == 1 ? "1 category will be created." : "\(created) categories will be created.") }
		let leftOff = accountLines.reduce(0) { $0 + Int($1.categoriesLeftOff) }
		let offAccounts = accountLines.indices.filter { accountLines[$0].categoriesLeftOff > 0 }
		if leftOff > 0 {
			if let only = offAccounts.first, offAccounts.count == 1 {
				let name = Self.accounts[only]
				losses.append(leftOff == 1
					? "1 row goes into \(name), which is off budget and doesn't use categories. Its category was left off."
					: "\(leftOff) rows go into \(name), which is off budget and doesn't use categories. Their categories were left off.")
			} else {
				losses.append("\(leftOff) rows go into off-budget accounts, which don't use categories. Their categories were left off.")
			}
		}

		return CsvImportPreview(
			provider: "csv",
			summary: CsvSummary(
				rowsInFile: UInt32(Self.rows.count), added: UInt32(importedRows.count), importedBefore: 0, repeatedIds: 0,
				matchedLeftOut: 0, linked: 0, notSelected: 0, notImported: UInt32(leftOutRows),
				moneyIn: importedRows.filter { $0.amount > 0 }.reduce(0) { $0 + $1.amount },
				moneyOut: importedRows.filter { $0.amount < 0 }.reduce(0) { $0 - $1.amount }
			),
			losses: losses, warnings: [], accounts: accountLines, categories: categoryLines, rows: [], ledgerBalance: nil,
			categoriesNote: nil
		)
	}

	func pairs(_ request: CsvPairsRequest) -> [CsvTransferPair] {
		guard !request.batch.isEmpty else { return [] }
		return [CsvTransferPair(
			first: CsvPairRow(transactionId: "csv-out", accountId: "checking", accountName: "Checking", date: "2026-11-28"),
			second: CsvPairRow(transactionId: "csv-in", accountId: "savings", accountName: "Joint Savings", date: "2026-11-28"),
			amount: 30_000, message: nil, marked: false
		)]
	}

	func savedMappings() -> [CsvSavedMapping] { lock.withLock { saved } }

	func save(_ request: CsvSaveMappingRequest) {
		lock.withLock {
			let entry = CsvSavedMapping(
				id: request.replaceId ?? UUID().uuidString, name: request.name, columnCount: UInt32(Self.columns.count), summary: [],
				preset: nil, accountId: request.accountId, mapping: request.mapping
			)
			if let at = saved.firstIndex(where: { $0.id == entry.id }) { saved[at] = entry } else { saved.append(entry) }
		}
	}

	func delete(_ id: String) { lock.withLock { saved.removeAll { $0.id == id } } }
}
#endif
