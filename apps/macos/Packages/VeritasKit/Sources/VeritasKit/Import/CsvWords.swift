import Foundation
import VeritasCore

/// What the CSV import says. The core writes the loss lines, the warnings and
/// the pair messages; these are the sheet's own.
public enum CsvWords {
	public static let importedGroup = "Imported"
	public static let title = "Import a CSV file"
	public static let unreadable = "We couldn't read this file. Export it from the other app again, or choose another one."
	public static let mappingNotSavedTitle = "The mapping wasn't saved"
	public static let mappingNotSaved = "Your transactions were imported, and we'll try to save the mapping again the next time you import with Remember this mapping on."

	public static let columnsHeading = "Columns"
	public static let noRole = "Not imported"
	public static let firstLineIsHeader = "First line is a header"
	public static let reverseSigns = "Reverse the signs"
	public static let tagExcluded = "Tag rows the file marks as excluded with #excluded"
	public static let nothingReadable = "No row can be read with these settings."
	public static let previewHeading = "The first rows as they will be imported"
	public static let startFromSaved = "Start from a Saved Mapping"
	public static let useSavedHeading = "Saved mappings that fit"
	public static let continueButton = "Continue"
	public static let backButton = "Back"
	public static let cancelButton = "Cancel"
	public static let delimiterQuestion = "We can't tell what separates the columns."
	public static let dateFormatQuestion = "How are the dates written?"
	public static let dateAmbiguous = "These dates can be read more than one way, so choose the order they're written in."
	public static let dateNoneFit = "These dates don't fit any of the three orders."
	public static let decimalMark = "Decimal mark"
	public static let tagSeparator = "Tags are separated by"
	public static let skipFirst = "Lines to skip at the start"
	public static let skipLast = "Lines to skip at the end"

	public static let accountsHeading = "Accounts in this file"
	public static let accountsIntro = "Choose where each account's rows go."
	public static let notImported = "Not imported"
	public static let useExisting = "Use an existing account"
	public static let createAccount = "Create new account…"
	public static let acceptExactAccounts = "Accept Exact Matches"
	public static let accountName = "Name"
	public static let accountType = "Type"
	public static let chooseType = "Choose a type"
	public static let chooseAccount = "Choose an account"

	public static let categoriesHeading = "Envelopes in this file"
	public static let leaveUncategorized = "Leave uncategorized"
	public static let useExistingCategory = "Use an existing envelope"
	public static let createCategory = "Create new envelope…"
	public static let acceptExactCategories = "Accept Exact Matches"
	public static let createRemaining = "Create the Rest in a Group Named \(importedGroup)"
	public static let categoryName = "Name"
	public static let categoryGroup = "Group"
	public static let chooseGroup = "Choose a group"
	public static let newGroup = "New group…"
	public static let newGroupName = "Group name"
	public static let chooseCategory = "Choose an envelope"

	public static let reviewHeading = "Review"
	public static let payingBillsHeading = "These look like bills and paychecks you were expecting"
	public static let interestHeading = "New"
	public static let heldBackHeading = "Not selected"
	public static let remember = "Remember this mapping"
	public static let saveAsNew = "Save as new"
	public static let mappingNameLabel = "Name"

	public static let pairsHeading = "These look like money moved between accounts"
	public static let makeSelected = "Mark as Move Money"
	public static let leaveAsTheyAre = "Leave as They Are"

	public static let mappingsTitle = "CSV mappings"
	public static let noMappings = "No saved mappings yet. When you import a CSV with Remember this mapping on, we save its mapping here."
	public static let rename = "Rename"
	public static let delete = "Delete"
	public static let done = "Done"
	public static let mappingsNotLoaded = "We couldn't load the saved mappings."
	public static let discardQuestion = "Discard the saved mappings?"
	public static let discardDetail = "This removes every saved mapping, including the ones we can't read, and it can't be undone."
	public static let mappingNotSavedUnreadable = "We can't read your saved mappings. Once you discard them in File › Import › Saved CSV Mappings…, you can save this one again."
	public static let mappingNotChanged = "We couldn't change the mapping."
	public static let mappingsUnreadable = "We can't read the saved mappings, so none are offered."
	public static let discardUnreadable = "Discard Mappings"
	public static let mappingsReadOnly = "This budget is read-only, so its mappings can't be changed."

	public static let fileExtensions = ["csv", "tsv", "txt"]

	/// A name the CSV import takes: the shell has no file type to go by, only the name the user chose.
	public static func isCsvName(_ name: String) -> Bool {
		fileExtensions.contains(URL(filePath: name).pathExtension.lowercased())
	}

	/// Some banks name an OFX or QIF download `.txt`, so a text file is a CSV only when it doesn't open like one of those.
	public static func isCsvFile(_ file: Data, named name: String) -> Bool {
		guard isCsvName(name) else { return false }
		guard URL(filePath: name).pathExtension.lowercased() == "txt" else { return true }
		let start = String(decoding: file.prefix(2048), as: UTF8.self).uppercased()
		return !["OFXHEADER", "<OFX", "!TYPE:"].contains { start.contains($0) }
	}

	public static func rows(_ count: Int) -> String { count == 1 ? "1 row" : "\(count) rows" }

	public static func intoAccount(file: String, account: String) -> String { "\(file) into \(account)" }

	public static func defaultMappingName(fileName: String, source: CsvImportModel.Source) -> String {
		if case .app(let expected?) = source { return presetTitle(expected) }
		let base = URL(filePath: fileName).deletingPathExtension().lastPathComponent
		return base.isEmpty ? "Bank" : base
	}

	public static func isOpeningBalanceName(_ name: String) -> Bool {
		name.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare("Starting Balances") == .orderedSame
	}

	public static func presetTitle(_ preset: CsvPreset) -> String {
		switch preset {
		case .mint: "Mint"
		case .monarch: "Monarch"
		case .copilot: "Copilot"
		case .ynab: "YNAB"
		}
	}

	public static func looksLike(_ preset: CsvPreset) -> String { "This looks like a \(presetTitle(preset)) export." }

	public static func proposal(_ proposal: CsvProposal) -> String? {
		switch proposal {
		case .none: nil
		case .saved(_, let name): "We filled these in from your saved mapping \(name), so check them before you continue."
		case .preset(let preset): "We filled these in from the \(presetTitle(preset)) layout, so check them before you continue."
		case .generic: "We matched these columns by their header names, so check them before you continue."
		}
	}

	public static func columnLabel(_ index: Int, header: String, hasHeader: Bool) -> String {
		hasHeader && !header.trimmingCharacters(in: .whitespaces).isEmpty ? header : "Column \(index + 1)"
	}

	public static func title(_ role: CsvRole) -> String {
		switch role {
		case .date: "Date"
		case .amount: "Amount"
		case .debit: "Debit"
		case .credit: "Credit"
		case .payee: "Payee"
		case .originalPayee: "Bank's description"
		case .memo: "Notes"
		case .category: "Envelope"
		case .balance: "Balance"
		case .tags: "Tags"
		case .account: "Account"
		case .id: "Transaction ID"
		case .direction: "Debit or credit"
		case .status: "Status"
		case .excluded: "Excluded"
		case .recurring: "Recurring"
		case .kind: "Type"
		case .accountMask: "Account number"
		case .parentCategory: "Envelope group"
		case .owner: "Owner"
		case .accountValue: "Account value"
		case .positionValue: "Position value"
		}
	}

	public static let roles: [CsvRole] = [
		.date, .amount, .debit, .credit, .direction, .payee, .originalPayee, .memo, .category, .parentCategory, .account, .accountMask,
		.balance, .tags, .id, .status, .excluded, .recurring, .kind, .owner
	]

	/// CSV-4.12: offered only when the file goes into a valued account.
	public static let valueRoles: [CsvRole] = [.accountValue, .positionValue]

	public static func title(_ format: CsvDateFormat) -> String {
		switch format {
		case .yearMonthDay: "Year, month, day (2026-03-04)"
		case .monthDayYear: "Month, day, year (03/04/2026)"
		case .dayMonthYear: "Day, month, year (04/03/2026)"
		}
	}

	public static func title(_ delimiter: CsvDelimiter) -> String {
		switch delimiter {
		case .comma: "Comma"
		case .semicolon: "Semicolon"
		case .tab: "Tab"
		case .pipe: "Vertical bar"
		}
	}

	public static func title(_ mark: CsvDecimalMark) -> String {
		switch mark {
		case .automatic: "Automatic"
		case .point: "Point (1,234.50)"
		case .comma: "Comma (1.234,50)"
		}
	}

	public static func title(_ separator: CsvTagSeparator) -> String {
		switch separator {
		case .comma: "Comma"
		case .semicolon: "Semicolon"
		case .pipe: "Vertical bar"
		case .space: "Space"
		case .whole: "Nothing: the whole cell is one tag"
		}
	}

	public static func problem(_ problem: CsvProblem) -> String {
		switch problem {
		case .noDate: "Choose the column that holds the date."
		case .noAmount: "Choose the amount column, or a debit column and a credit column."
		case .amountAndDebitCredit: "Use one amount column, or debit and credit columns, not both."
		case .debitWithoutCredit: "A debit column needs a credit column too."
		case .roleUsedTwice(let role): "\(title(role)) is set on more than one column."
		case .noDateFormat: "Choose how the dates are written."
		case .noAccount: "Choose the column that holds the account name."
		case .directionWithoutAmount: "A debit or credit marker needs an amount column."
		case .twoValueColumns: "Use one value column, not both."
		case .valueWithAccounts: "A value column sets one account's value, so it can't be used with an account column."
		}
	}

	public static func notice(_ notice: CsvNotice) -> String {
		switch notice {
		case .allOneSign:
			"Every amount in this file has the same sign, which can mean spending is coming through as positive. If it is, turn on Reverse the signs."
		case .balanceSuggestsReversed:
			"The balance column suggests these amounts have the wrong sign, which Reverse the signs would fix."
		case .ynabRegister:
			"This is a YNAB register, and importing it with File › Import › From YNAB… keeps its starting balances, splits and money moved between accounts."
		}
	}

	public static func unreadableRows(_ count: UInt32) -> String {
		count == 1 ? "1 row can't be read." : "\(count) rows can't be read."
	}

	public static func refusal(number: UInt32, reason: String) -> String { "Row \(number): \(reason)" }

	public static func shortTitle(_ format: CsvDateFormat) -> String {
		switch format {
		case .yearMonthDay: "Y M D"
		case .monthDayYear: "M D Y"
		case .dayMonthYear: "D M Y"
		}
	}

	public static func provenFormat(_ format: CsvDateFormat) -> String { "Every date in this file is written \(order(format))." }

	static func order(_ format: CsvDateFormat) -> String {
		switch format {
		case .yearMonthDay: "year, month, day"
		case .monthDayYear: "month, day, year"
		case .dayMonthYear: "day, month, year"
		}
	}

	/// "01/02/2026 is 2026-01-02 or 2026-02-01" (CSV-4.2).
	public static func ambiguousSample(_ sample: CsvDateSample) -> String {
		let dates = sample.readings.map(\.date)
		guard let last = dates.last else { return sample.text }
		let head = dates.dropLast().joined(separator: ", ")
		return "\(sample.text) is \(head.isEmpty ? last : "\(head) or \(last)")"
	}

	/// The first block of the review (CSV-12): what the file adds and what it leaves out.
	public static func planLines(_ summary: CsvSummary, format: MoneyFormat) -> [String] {
		[
			rowsAdded(inFile: summary.rowsInFile, added: summary.added),
			leftOut(importedBefore: summary.importedBefore, matched: summary.matchedLeftOut, imported: summary.importedLeftOut),
			summary.added == 0 ? nil : moneyTotals(moneyIn: summary.moneyIn, moneyOut: summary.moneyOut, format: format)
		].compactMap { $0 }
	}

	/// "This file has 12 rows, and we'll add 10 of them."
	static func rowsAdded(inFile: UInt32, added: UInt32) -> String {
		let file = inFile == 1 ? "This file has 1 row" : "This file has \(inFile) rows"
		let adding = switch added {
		case 0: inFile == 1 ? "we won't add it" : "we won't add any of them"
		case inFile: inFile == 1 ? "we'll add it" : "we'll add all \(inFile)"
		default: "we'll add \(added) of them"
		}
		return "\(file), and \(adding)."
	}

	/// "We're leaving out 1 that was imported before and 2 that match entries you made."
	static func leftOut(importedBefore: UInt32, matched: UInt32, imported: UInt32) -> String? {
		let reasons = [
			importedBefore == 0 ? nil : importedBefore == 1 ? "1 that was imported before" : "\(importedBefore) that were imported before",
			matched == 0 ? nil : ImportWords.matchingEntries(Int(matched)),
			imported == 0 ? nil : ImportWords.matchingImports(Int(imported))
		].compactMap { $0 }
		return reasons.isEmpty ? nil : "We're leaving out \(ImportWords.list(reasons))."
	}

	/// CL12, after the import.
	public static func possiblePairs(_ count: Int) -> String {
		count == 1
			? "We found 1 pair. If you check it, it becomes a single move between two accounts."
			: "We found \(count) pairs, and each one you check becomes a single move between two accounts."
	}

	public static func balanceOffered(_ balance: ImportLedgerBalance, format: MoneyFormat) -> String {
		let amount = format.currency(balance.amount)
		return balance.asOf.map { "The file's balance is \(amount) on \($0)." } ?? "The file's balance is \(amount)."
	}

	public static func moneyTotals(moneyIn: Int64, moneyOut: Int64, format: MoneyFormat) -> String {
		"Money in \(format.currency(moneyIn)), money out \(format.currency(moneyOut))."
	}

	public static func exactMatch(_ name: String) -> String { "Use \(name)" }

	public static func exactMatch(group: String, category: String) -> String { "Use \(group) › \(category)" }

	/// "3 rows, 2 on budget and 1 off budget". The split shows which rows keep a category (CSV-7.4).
	public static func categoryRows(total: UInt32, onBudget: UInt32, offBudget: UInt32) -> String {
		guard offBudget > 0 else { return rows(Int(total)) }
		return "\(rows(Int(total))), \(onBudget) on budget and \(offBudget) off budget"
	}

	public static func accountRows(total: UInt32, categorized: UInt32, leftOff: UInt32) -> String {
		var text = rows(Int(total))
		if categorized > 0 { text += ", \(categorized) with an envelope" }
		if leftOff > 0 { text += leftOff == 1 ? ", 1 would lose it" : ", \(leftOff) would lose it" }
		return text
	}

	/// Beside the type choice: what an off-budget type would leave off (CSV-9.5).
	public static func leftOffIfOffBudget(_ categorized: UInt32) -> String? {
		guard categorized > 0 else { return nil }
		return categorized == 1
			? "1 row has an envelope, which an off-budget account can't keep."
			: "\(categorized) rows have envelopes, which an off-budget account can't keep."
	}

	public static func importButton(adding: Int) -> String {
		switch adding {
		case 0: "Import"
		case 1: "Import 1 Transaction"
		default: "Import \(adding) Transactions"
		}
	}

	/// `toImported` is how many of `linked` are to a row an earlier file brought in.
	public static func summary(added: Int, linked: Int, toImported: Int = 0) -> String {
		ImportWords.summary(adding: added, linking: linked - toImported, linkingToImported: toImported)
	}

	public static func updateSaved(_ name: String) -> String { "Update \(name)" }

	public static func pairLine(_ pair: CsvTransferPair, format: MoneyFormat) -> String {
		"\(format.currency(abs(pair.amount))) from \(pair.first.accountName) to \(pair.second.accountName)"
	}

	public static func pairDates(_ pair: CsvTransferPair) -> String {
		pair.first.date == pair.second.date ? pair.first.date : "\(pair.first.date) and \(pair.second.date)"
	}

	public static let markedByFile = "The file marks both as money moved between accounts."

	public static func columns(_ count: UInt32) -> String { count == 1 ? "1 column" : "\(count) columns" }

	public static func deleteQuestion(_ name: String) -> String { "Delete \(name)?" }
}
