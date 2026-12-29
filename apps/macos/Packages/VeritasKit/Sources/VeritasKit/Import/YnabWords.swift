import Foundation
import VeritasCore

/// The words of the YNAB import (docs/finance/ynab-import-export.md). The core
/// writes the loss lines; the plan summary and the questions are written here.
public enum YnabWords {
	public static let menuTitle = "Import from YNAB…"
	public static let pickerMessage = "Choose the register and the plan from YNAB's export, or the zip that holds both."
	public static let sheetTitle = "Import from YNAB"
	public static let defaultName = "YNAB budget"
	static let bug = "A bug stopped this import, so cancel and try it again."
	public static let unreadable = "We can't read these files as a YNAB export."

	public static let basicsHeading = "Name the new budget"
	public static let accountsHeading = "What kind of account is each one?"
	public static let categoriesHeading = "Categories"
	public static let reviewHeading = "Review"

	public static let filesLabel = "Files"
	public static let nameLabel = "Name"
	public static let currencyLabel = "Currency"
	public static let chooseCurrency = "Choose a currency"
	public static let refusedHeading = "Rows that can't be read"
	public static let numberFormatLabel = "Number format"

	public static let accountsIntro = "YNAB's file doesn't say what kind of account each one is, so choose a type for each."
	public static let acceptSuggested = "Accept Suggested"
	public static let chooseType = "Choose a type"
	public static let looksOffBudget = "Looks like an off-budget account."
	public static let paymentPayee = "In YNAB, transfers with this account are labeled Payment."

	public static let incomeQuestion = "Which YNAB category holds your income?"
	public static let incomeNone = "None of these is income"
	public static let chooseIncome = "Choose a category"
	public static let incomeNote = "Any YNAB category you don't pick becomes a spending envelope, so money coming into it reduces spending."
	public static let incomeGroupLabel = "Income group"
	public static let incomeCategoryLabel = "Income category"

	public static let paymentHeading = "Card payment categories"
	public static let paymentIntro = "We don't give card payments an envelope, because a card purchase comes out of its own envelope and paying the card moves money between accounts."
	public static let paymentLeaveOut = "Leave out"
	public static let paymentGroupText = "In the Credit Card Payments group."

	public static let hideHeading = "Categories with nothing assigned and no transactions"
	public static let hideIntro = "Check any you'd like hidden in the new budget."
	public static let hide = "Hide"

	public static let namesHeading = "Names that clash"
	public static let createdHeading = "Groups and envelopes we'll create"

	public static let findingsHeading = "Figures that don't match YNAB"
	public static let paymentReviewHeading = "Assigned to card payment categories"

	public static let useDateOrder = "How are the dates written?"
	public static let chooseDateOrder = "Choose an order"
	public static let noDateFits = "No date order fits every date in these files."

	public static let cancelButton = "Cancel"
	public static let backButton = "Back"
	public static let continueButton = "Continue"
	public static let createButton = "Create Budget"

	public static let pairsHeading = "These look like money moved between accounts"
	public static let makeSelected = "Mark as Move Money"
	public static let leaveAsTheyAre = "Leave as They Are"

	public static func count(_ n: UInt32, _ plural: String, _ singular: String) -> String {
		n == 1 ? "1 \(singular)" : "\(n) \(plural)"
	}

	/// The plan summary: the first block of the review, a line of 0 omitted except the first.
	public static func planLines(_ summary: YnabSummary, format: MoneyFormat) -> [String] {
		var lines = [importLine(summary)]
		if summary.imported > 0 {
			lines.append("Money in \(format.currency(summary.moneyIn)), money out \(format.currency(summary.moneyOut)).")
		}
		return lines
	}

	/// "The register file has 120 rows, and we'll import 118 of them. We'll also create 5 accounts and 20 envelopes."
	static func importLine(_ summary: YnabSummary) -> String {
		let records = summary.registerRecords
		let file = records == 1 ? "The register file has 1 row" : "The register file has \(records) rows"
		let importing = switch summary.imported {
		case 0: records == 1 ? "we won't import it" : "we won't import any of them"
		case records: records == 1 ? "we'll import it" : "we'll import all \(records)"
		default: "we'll import \(summary.imported) of them"
		}
		let created = [
			summary.accounts == 0 ? nil : count(summary.accounts, "accounts", "account"),
			summary.categories == 0 ? nil : count(summary.categories, "envelopes", "envelope")
		].compactMap { $0 }
		let sentence = "\(file), and \(importing)"
		guard !created.isEmpty else { return sentence + "." }
		let accountsAndEnvelopes = created.joined(separator: " and ")
		return "\(sentence). We'll \(summary.imported == 0 ? "" : "also ")create \(accountsAndEnvelopes)."
	}

	public static func blocker(_ blocker: YnabBlocker) -> String? {
		switch blocker {
		case .dateOrder, .accountTypes, .income: nil
		case .decimalMark(let message): message
		case .nothingReadable: "We couldn't read any row of the register file."
		case .currency(_, _, let message): message
		case .names(let problems): problems.joined(separator: " ")
		}
	}

	public static func refusalLine(_ refusal: CsvRefusal) -> String { "Row \(refusal.number): \(refusal.reason)" }

	public static func moreRefused(shown: Int, total: UInt32) -> String? {
		total > UInt32(shown) ? "Showing the first \(shown) of \(total)." : nil
	}

	public static func source(_ source: YnabSource) -> String { "\(source.group) › \(source.category)" }

	public static func accountCounts(_ line: YnabAccountLine) -> String {
		var text = count(line.rows, "rows", "row")
		if line.rowsLosingCategory > 0 {
			text += ", \(count(line.rowsLosingCategory, "with envelopes", "with an envelope")) that an off-budget account would lose"
		}
		return text
	}

	public static func evidence(_ evidence: YnabAccountEvidence) -> String? {
		switch evidence {
		case .creditCard: "Its name matches one of YNAB's card payment categories."
		case .looksOffBudget: looksOffBudget
		case .paymentPayee: paymentPayee
		}
	}

	public static func findingLine(_ finding: YnabFinding, format: MoneyFormat) -> String {
		let kind = switch finding.kind {
		case .activity: "Activity"
		case .available: "Available"
		}
		return "\(finding.category), \(monthName(finding.month)): \(kind) \(format.currency(finding.veritas)) here, \(format.currency(finding.ynab)) in YNAB, a difference of \(format.currency(finding.difference))."
	}

	public static func paymentMonths(_ review: YnabPaymentReview, format: MoneyFormat) -> [String] {
		review.months.map { "\(monthName($0.month)): \(format.currency($0.amount))" }
	}

	public static func monthName(_ month: Month) -> String {
		var parts = DateComponents()
		parts.year = Int(month.year)
		parts.month = Int(month.month)
		parts.day = 1
		guard let date = Calendar(identifier: .gregorian).date(from: parts) else { return "\(month.year)-\(month.month)" }
		return date.formatted(.dateTime.month(.wide).year().locale(Locale(identifier: "en_US")))
	}

	public static func moreFindings(shown: Int, total: UInt32) -> String? {
		total > UInt32(shown) ? "Showing the first \(shown) of \(total)." : nil
	}
}
