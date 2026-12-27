import VeritasCore

/// Which transaction in each loan's account a payment is, as far as the person has said (LN-5.8).
public struct LoanSideAnswers: Hashable, Sendable {
	public enum Pick: Hashable, Sendable {
		case existing(String)
		case addNew
	}

	private var picks: [String: Pick] = [:]

	public init() {}

	/// An answer that is no longer one of the choices doesn't count.
	public subscript(question: LoanSideQuestion) -> Pick? {
		get {
			switch picks[question.loanAccountId] {
			case .existing(let id)? where !question.choices.contains { $0.id == id }: nil
			case let pick: pick
			}
		}
		set { picks[question.loanAccountId] = newValue }
	}

	public func answers(_ questions: [LoanSideQuestion]) -> Bool {
		questions.allSatisfy { self[$0] != nil }
	}

	public func sides(for questions: [LoanSideQuestion]) -> [LoanSide] {
		questions.compactMap { question in
			switch self[question] {
			case .existing(let id)?: LoanSide(loanAccountId: question.loanAccountId, transactionId: id)
			case .addNew?: LoanSide(loanAccountId: question.loanAccountId, transactionId: nil)
			case nil: nil
			}
		}
	}
}
