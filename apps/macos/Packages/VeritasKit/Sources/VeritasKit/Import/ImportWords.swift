import Foundation

/// What the import sheet says. The core writes the loss and warning lines;
/// these are the sheet's own.
public enum ImportWords {
	public static let title = "Import transactions"
	public static let nothingNew = "Nothing in this file is new."
	public static let chooseDateOrder = "These dates can be read two ways."
	public static let currencyConfirm = "Import amounts as written"
	public static let markCleared = "Mark them cleared"
	public static let link = "Link to your entry"
	public static let addAsNew = "Add as new"
	public static let leaveOut = "Leave out"

	public static func intoAccount(file: String, account: String) -> String {
		"\(file) into \(account)"
	}

	public static func currencyMismatch(file: String, budget: String) -> String {
		"This file is in \(file) and this budget is in \(budget), so amounts come in as written, without conversion."
	}

	public static func alreadyImported(_ count: Int) -> String {
		count == 1
			? "1 row was imported before and is left out."
			: "\(count) rows were imported before and are left out."
	}

	public static func rows(_ count: Int) -> String {
		count == 1 ? "1 row" : "\(count) rows"
	}

	public static func choiceLabel(for row: String) -> String {
		"What to do with \(row)"
	}

	public static func matchedLeftOut(_ count: Int) -> String {
		count == 1
			? "1 row matches an entry you made and is left out."
			: "\(count) rows match entries you made and are left out."
	}

	public static func summary(adding: Int, linking: Int, matchedLeftOut: Int = 0) -> String {
		var parts: [String] = []
		if adding > 0 { parts.append(adding == 1 ? "Adds 1 transaction." : "Adds \(adding) transactions.") }
		if linking > 0 { parts.append(linking == 1 ? "Links 1 to a transaction you entered." : "Links \(linking) to transactions you entered.") }
		if matchedLeftOut > 0 { parts.append(Self.matchedLeftOut(matchedLeftOut)) }
		return parts.isEmpty ? "Nothing is selected." : parts.joined(separator: " ")
	}

	public static func importButton(adding: Int, linking: Int) -> String {
		switch adding {
		case 0: "Import"
		case 1: "Import 1 Transaction"
		default: "Import \(adding) Transactions"
		}
	}
}
