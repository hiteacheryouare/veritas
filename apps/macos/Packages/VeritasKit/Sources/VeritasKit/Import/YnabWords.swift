import Foundation
import VeritasCore

/// The words of the YNAB import (docs/finance/ynab-import-export.md). The core
/// writes the loss lines; the plan summary and the questions are written here.
public enum YnabWords {
	public static let menuTitle = "Import from YNAB…"
	public static let pickerMessage = "Choose the register and the plan from YNAB's export, or the zip that holds both."
	public static let sheetTitle = "Import from YNAB"
	public static let defaultName = "YNAB budget"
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
	public static let paymentPayee = "Its transfers are paid to a Payment payee."

	public static let incomeQuestion = "Which YNAB category holds your income?"
	public static let incomeNone = "None of these is income"
	public static let chooseIncome = "Choose a category"
	public static let incomeNote = "Any YNAB category you don't pick becomes a spending envelope, so money coming into it reduces spending."
	public static let incomeGroupLabel = "Income group"
	public static let incomeCategoryLabel = "Income category"

	public static let paymentHeading = "Card payment categories"
	public static let paymentIntro = "Veritas doesn't use an envelope for card payments. A card purchase comes out of its own envelope, and paying the card moves money between accounts."
	public static let paymentLeaveOut = "Leave out"
	public static let paymentGroupText = "In the Credit Card Payments group."

	public static let hideHeading = "No assigned money and no rows"
	public static let hideIntro = "Check the categories you want to hide."
	public static let hide = "Hide"

	public static let namesHeading = "Names that clash"
	public static let createdHeading = "Will be created"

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
	public static let pairsIntro = "Each pair you check becomes one move between two accounts."
	public static let makeSelected = "Mark as Move Money"
	public static let leaveAsTheyAre = "Leave as They Are"

	public static func count(_ n: UInt32, _ plural: String, _ singular: String) -> String {
		n == 1 ? "1 \(singular)" : "\(n) \(plural)"
	}

	/// The plan summary: the first block of the review, a line of 0 omitted except the first.
	public static func planLines(_ summary: YnabSummary, format: MoneyFormat) -> [String] {
		var lines = [
			summary.registerRecords == 1 ? "1 row in the register file." : "\(summary.registerRecords) rows in the register file.",
			summary.imported == 1 ? "1 row will be imported." : "\(summary.imported) rows will be imported."
		]
		if summary.accounts > 0 {
			lines.append(summary.accounts == 1 ? "1 account will be created." : "\(summary.accounts) accounts will be created.")
		}
		if summary.categories > 0 {
			lines.append(summary.categories == 1 ? "1 category will be created." : "\(summary.categories) categories will be created.")
		}
		if summary.imported > 0 {
			lines.append("Money in \(format.currency(summary.moneyIn)), money out \(format.currency(summary.moneyOut)).")
		}
		return lines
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
		case .creditCard: "Named like a card payment category."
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
