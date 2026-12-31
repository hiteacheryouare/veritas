import Foundation
import Observation
import VeritasCore

/// The editable "Value on {date}" field of an import review (VAL-10.1,
/// CSV-4.12). It starts at what the file says. A blank field imports the rows
/// without a value. A file with no date leaves the date for the user to pick;
/// it never defaults to today.
@MainActor
@Observable
public final class StatementValueField {
	public let review: ImportStatementValue
	public var date: Date?
	public let amount: AmountFieldModel
	public let latestDate: Date

	public init(review: ImportStatementValue, style: NumberStyle, today: String, reader: any AmountReader = CoreAmountReader()) {
		self.review = review
		date = review.date.flatMap { CivilDate.date($0) }
		amount = AmountFieldModel(amount: review.value ?? 0, style: style, reader: reader)
		if review.value == nil { amount.type("") }
		latestDate = CivilDate.date(today) ?? AppClock.shared.now
	}

	/// The same field for the file read again, with what the person typed in the last one.
	func keepingTyped(from last: StatementValueField?) -> StatementValueField {
		guard let last, !last.isAsFiled else { return self }
		date = last.date
		if !last.amount.isUntouched { amount.type(last.amount.text) }
		return self
	}

	public var label: String {
		guard let date else { return "Value" }
		return "Value on \(RegisterDates.full(CivilDate.text(date)))"
	}

	/// VAL-10.3's line, or that the account already has this value.
	public var replacesLine: String? {
		if review.unchanged { return "The account already has this statement's value." }
		return review.replacesLine
	}

	public var summedLine: String? {
		review.summedRows.map { $0 == 1 ? "The sum of 1 row." : "The sum of \($0) rows." }
	}

	public var movedLine: String? { review.movedLine }

	/// VAL-10.1: the file's value is below 0, so the field starts empty.
	public var belowZeroLine: String? { review.belowZeroLine }

	/// The field still holds what the file gave it.
	public var isAsFiled: Bool {
		amount.isUntouched && date == review.date.flatMap { CivilDate.date($0) }
	}

	public var isBlank: Bool { amount.text.trimmingCharacters(in: .whitespaces).isEmpty }

	/// Picks a date when the file gave none: the user still chooses it in the picker.
	public func chooseDate() {
		if date == nil { date = latestDate }
	}

	public enum Outcome: Equatable {
		case none
		case value(ImportValue)
		case problem(String)
	}

	/// What to send with the import.
	public func outcome() async -> Outcome {
		if isBlank { return .none }
		guard let value = await amount.commit() else {
			return .problem(amount.problem ?? "Enter the account's value.")
		}
		guard let date else { return .problem("Choose the date this value is for.") }
		return .value(ImportValue(date: CivilDate.text(date), value: value))
	}
}
