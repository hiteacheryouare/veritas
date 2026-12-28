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

	/// Every answer given so far. The core uses an answer only while it still fits, so none is left out
	/// because the last read, already answered, asked nothing.
	public var all: [LoanSide] {
		picks.sorted { $0.key < $1.key }.map { loan, pick in
			switch pick {
			case .existing(let id): LoanSide(loanAccountId: loan, transactionId: id)
			case .addNew: LoanSide(loanAccountId: loan, transactionId: nil)
			}
		}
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
