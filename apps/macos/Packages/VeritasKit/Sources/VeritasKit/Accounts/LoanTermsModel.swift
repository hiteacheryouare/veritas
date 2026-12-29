import Foundation
import Observation
import VeritasCore

/// A loan's optional terms (R-DEBT-1): rate, payment, payment day and lender.
@MainActor
@Observable
public final class LoanTermsModel: Identifiable {
	public let id = UUID()
	public var rateText: String
	public let payment: AmountFieldModel
	public var paymentDay: UInt8?
	public var lender: String
	public private(set) var problem: String?

	@ObservationIgnored private let workspace: WorkspaceModel

	public init(workspace: WorkspaceModel, terms: LoanTerms? = nil, reader: any AmountReader = CoreAmountReader()) {
		self.workspace = workspace
		let style = workspace.numberStyle
		rateText = terms?.rateE8.map { interestRateText(rateE8: $0, style: style) } ?? ""
		payment = AmountFieldModel(amount: terms?.payment ?? 0, style: style, reader: reader)
		if terms?.payment == nil { payment.type("") }
		paymentDay = terms?.paymentDay
		lender = terms?.lender ?? ""
	}

	/// What's typed as terms, or `nil` with `problem` set when a field can't be read.
	public func terms() async -> LoanTerms? {
		var terms = LoanTerms(rateE8: nil, payment: nil, paymentDay: nil, lender: nil)
		let rate = rateText.trimmingCharacters(in: .whitespaces)
		if !rate.isEmpty {
			guard case .rate(let rateE8) = readInterestRate(text: rate) else {
				problem = "We can't read \(rate) as a rate. Enter a percent, such as 6.25."
				return nil
			}
			terms.rateE8 = rateE8
		}
		if !payment.text.trimmingCharacters(in: .whitespaces).isEmpty {
			guard let amount = await payment.commit() else {
				problem = payment.problem
				return nil
			}
			terms.payment = amount
		}
		terms.paymentDay = paymentDay
		let name = lender.trimmingCharacters(in: .whitespaces)
		terms.lender = name.isEmpty ? nil : name
		problem = nil
		return terms
	}

	@discardableResult
	public func save(to accountID: String) async -> Bool {
		guard let terms = await terms() else { return false }
		return await workspace.change { session -> Bool in
			try await session.setLoanTerms(accountID, terms)
			return true
		} ?? false
	}
}
