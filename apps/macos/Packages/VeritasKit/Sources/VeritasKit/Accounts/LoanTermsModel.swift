import Foundation
import Observation
import VeritasCore

/// A loan's optional terms (R-DEBT-1): rate, payment, payment day and lender.
@MainActor
@Observable
public final class LoanTermsModel: Identifiable {
	public let id = UUID()
	public var rateText: String {
		didSet { if rateText != oldValue { question.typedAnother() } }
	}
	public let payment: AmountFieldModel
	public var paymentDay: UInt8?
	public var lender: String
	public private(set) var problem: String?
	private var question: LoanRateQuestion

	@ObservationIgnored private let workspace: WorkspaceModel

	public init(workspace: WorkspaceModel, terms: LoanTerms? = nil, reader: any AmountReader = CoreAmountReader()) {
		self.workspace = workspace
		let style = workspace.numberStyle
		question = LoanRateQuestion(known: terms?.rateE8)
		rateText = terms?.rateE8.map { interestRateText(rateE8: $0, style: style) } ?? ""
		payment = AmountFieldModel(amount: terms?.payment ?? 0, style: style, reader: reader)
		if terms?.payment == nil { payment.type("") }
		paymentDay = terms?.paymentDay
		lender = terms?.lender ?? ""
	}

	/// A rate above 100%, once they have tried to save it.
	public var rateWarning: String? { question.asked.map(InterestWords(workspace).aboveAHundred) }

	public var linesToRead: LinesToRead { LinesToRead(warnings: ["rate": rateWarning]) }

	/// `typedTerms()`, or `nil` when `rateWarning` is new.
	public func terms(having read: LinesToRead) async -> LoanTerms? {
		guard let terms = await typedTerms() else { return nil }
		return linesToRead.stops(read) ? nil : terms
	}

	/// What's typed as terms, with `rateWarning` set for a rate above 100%, or `nil` with `problem` set when a field can't be read.
	public func typedTerms() async -> LoanTerms? {
		var terms = LoanTerms(rateE8: nil, payment: nil, paymentDay: nil, lender: nil)
		if !payment.text.trimmingCharacters(in: .whitespaces).isEmpty {
			guard let amount = await payment.commit() else {
				problem = payment.problem
				return nil
			}
			terms.payment = amount
		}
		let rate = rateText.trimmingCharacters(in: .whitespaces)
		if !rate.isEmpty {
			let read = readLoanRate(text: rate)
			guard case .rate(let rateE8) = read else {
				problem = InterestWords.problem(read, typed: rate, isLoan: true)
				return nil
			}
			terms.rateE8 = rateE8
		}
		terms.paymentDay = paymentDay
		let name = lender.trimmingCharacters(in: .whitespaces)
		terms.lender = name.isEmpty ? nil : name
		problem = nil
		if let rate = terms.rateE8 { question.ask(about: rate) }
		return terms
	}

	@discardableResult
	public func save(to accountID: String, having read: LinesToRead) async -> Bool {
		guard let terms = await terms(having: read) else { return false }
		return await workspace.change { session -> Bool in
			try await session.setLoanTerms(accountID, terms)
			return true
		} ?? false
	}
}
