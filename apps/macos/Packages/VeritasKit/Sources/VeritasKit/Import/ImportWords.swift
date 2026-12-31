import Foundation
import VeritasCore

/// What the import sheet says. The core writes the loss and warning lines;
/// these are the sheet's own.
public enum ImportWords {
	public static let title = "Import transactions"
	public static let nothingNew = "Nothing in this file is new."
	public static let chooseDateOrder = "These dates can be read two ways, depending on the order they're written in."
	public static let currencyConfirm = "Import amounts as written"
	public static let markCleared = "Mark imported transactions cleared"
	public static let link = "Link to your entry"
	public static let linkToImported = "Link to the imported one"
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

	public static func link(to existing: ImportExistingRow?) -> String {
		existing?.imported == true ? linkToImported : link
	}

	public static func matchedHeading(_ existing: [ImportExistingRow]) -> String {
		if existing.allSatisfy({ !$0.imported }) { return "These look like transactions you entered" }
		if existing.allSatisfy(\.imported) { return "These look like transactions from earlier imports" }
		return "These look like transactions already in this account"
	}

	/// The line under a matched row: the one already here, and what linking to it leaves alone.
	public static func already(_ existing: ImportExistingRow, others: UInt32, format: MoneyFormat) -> String {
		let details = [existing.date, format.currency(existing.amount), existing.payee, existing.notes].compactMap(\.self).filter { !$0.isEmpty }
		let source = existing.imported ? "From an earlier import" : "Yours"
		var sentences = [endWithPeriod("\(source): \(details.joined(separator: ", "))")]
		if let payee = existing.importedPayee { sentences.append("The earlier file called it “\(payee)”.") }
		if existing.reconciled { sentences.append("It's reconciled, so linking changes nothing else about it.") }
		if others > 0 { sentences.append(others == 1 ? "1 other also fits." : "\(others) others also fit.") }
		return sentences.joined(separator: " ")
	}

	public static func matchedLeftOut(_ entered: Int, imported: Int = 0) -> String {
		if imported == 0 {
			return entered == 1
				? "1 row matches an entry you made and is left out."
				: "\(entered) rows match entries you made and are left out."
		}
		if entered == 0 {
			return imported == 1
				? "1 row matches a transaction from an earlier import and is left out."
				: "\(imported) rows match transactions from earlier imports and are left out."
		}
		let yours = entered == 1 ? "1 row that matches an entry you made" : "\(entered) rows that match entries you made"
		return "We're leaving out \(yours) and \(matchingImports(imported))."
	}

	static func matchingEntries(_ count: Int) -> String {
		count == 1 ? "1 that matches an entry you made" : "\(count) that match entries you made"
	}

	static func matchingImports(_ count: Int) -> String {
		count == 1 ? "1 that matches a transaction from an earlier import" : "\(count) that match transactions from earlier imports"
	}

	private static func links(_ entered: Int, imported: Int) -> String? {
		let targets = [
			entered == 0 ? nil : entered == 1 ? "1 to a transaction you entered" : "\(entered) to transactions you entered",
			imported == 0 ? nil : imported == 1 ? "1 to a transaction from an earlier import" : "\(imported) to transactions from earlier imports"
		].compactMap(\.self)
		return targets.isEmpty ? nil : "links \(targets.joined(separator: " and "))"
	}

	/// "A, B and C".
	static func list(_ parts: [String]) -> String {
		guard let last = parts.last, parts.count > 1 else { return parts.first ?? "" }
		return "\(parts.dropLast().joined(separator: ", ")) and \(last)"
	}

	public static func summary(
		adding: Int, linking: Int, linkingToImported: Int = 0, interest: Int = 0, matchedLeftOut: Int = 0, importedLeftOut: Int = 0
	) -> String {
		var actions: [String] = []
		if adding > 0 { actions.append(adding == 1 ? "adds 1 transaction" : "adds \(adding) transactions") }
		if let linked = links(linking, imported: linkingToImported) { actions.append(linked) }
		if interest > 0 {
			actions.append(interest == 1 ? "replaces 1 interest entry with your bank's figure" : "replaces \(interest) interest entries with your bank's figures")
		}
		guard !actions.isEmpty else {
			return matchedLeftOut + importedLeftOut > 0 ? Self.matchedLeftOut(matchedLeftOut, imported: importedLeftOut) : "Nothing is selected."
		}
		let joined = list(actions)
		let sentence = joined.prefix(1).uppercased() + joined.dropFirst()
		let leftOut = [
			matchedLeftOut == 0 ? nil : matchingEntries(matchedLeftOut),
			importedLeftOut == 0 ? nil : matchingImports(importedLeftOut)
		].compactMap(\.self)
		return sentence + (leftOut.isEmpty ? "." : ", leaving out \(list(leftOut)).")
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
