import Foundation

/// What the import sheet says. The core writes the loss and warning lines;
/// these are the sheet's own.
public enum ImportWords {
	public static let title = "Import transactions"
	public static let nothingNew = "Nothing in this file is new."
	public static let chooseDateOrder = "These dates can be read two ways, depending on the order they're written in."
	public static let currencyConfirm = "Import amounts as written"
	public static let markCleared = "Mark imported transactions cleared"
	public static let link = "Link to your entry"
	public static let addAsNew = "Add as new"
	public static let leaveOut = "Leave out"

	public static func bankFileDetail(into account: String?) -> String {
		guard let account else { return "An OFX, QFX, QIF or CSV file, into whichever account you have open, so open one first." }
		return "An OFX, QFX, QIF or CSV file, into \(endWithPeriod(account))"
	}

	public static func useAmount(_ amount: String) -> String {
		"Use \(amount)"
	}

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

	public static func summary(adding: Int, linking: Int, interest: Int = 0, matchedLeftOut: Int = 0) -> String {
		var actions: [String] = []
		if adding > 0 { actions.append(adding == 1 ? "adds 1 transaction" : "adds \(adding) transactions") }
		if linking > 0 { actions.append(linking == 1 ? "links 1 to a transaction you entered" : "links \(linking) to transactions you entered") }
		if interest > 0 {
			actions.append(interest == 1 ? "replaces 1 interest entry with your bank's figure" : "replaces \(interest) interest entries with your bank's figures")
		}
		guard let last = actions.last else {
			return matchedLeftOut > 0 ? Self.matchedLeftOut(matchedLeftOut) : "Nothing is selected."
		}
		let joined = actions.count > 1 ? "\(actions.dropLast().joined(separator: ", ")) and \(last)" : last
		var sentence = joined.prefix(1).uppercased() + joined.dropFirst()
		if matchedLeftOut > 0 {
			sentence += matchedLeftOut == 1 ? ", leaving out 1 that matches an entry you made" : ", leaving out \(matchedLeftOut) that match entries you made"
		}
		return sentence + "."
	}

	/// The core's own words when an import doesn't match its review.
	static let changedSinceReview = "The file or your transactions changed since you reviewed the import, so review it again."

	public static func importButton(adding: Int, linking: Int) -> String {
		switch adding {
		case 0: "Import"
		case 1: "Import 1 Transaction"
		default: "Import \(adding) Transactions"
		}
	}
}
