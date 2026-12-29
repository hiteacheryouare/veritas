import Testing
import VeritasCore
@testable import VeritasKit

/// Which of the loan's transactions a payment is, once the person has said (LN-5.8).
struct LoanSideAnswersTests {
	private static func question(_ ids: [String]) -> LoanSideQuestion {
		LoanSideQuestion(loanAccountId: "loan", loanName: "Car loan", choices: ids.map { LoanSideChoice(id: $0, date: "2026-10-12", payee: nil, amount: 41_200) })
	}

	@Test func aPickedTransactionThatStopsFittingIsAskedAgain() {
		let first = Self.question(["october", "september"]), moved = Self.question(["september"])
		var answers = LoanSideAnswers()
		#expect(!answers.answers([first]))
		answers[first] = .existing("october")
		#expect(answers.answers([first]) && answers.sides(for: [first]).map(\.transactionId) == ["october"])

		#expect(answers[moved] == nil && !answers.answers([moved]), "the date changed and October's no longer fits")
		#expect(answers.sides(for: [moved]).isEmpty)
		answers[moved] = .existing("september")
		#expect(answers.answers([moved]) && answers.answers([first]))
	}

	@Test func addingANewOneFitsWhateverTheDate() {
		var answers = LoanSideAnswers()
		answers[Self.question(["october"])] = .addNew
		#expect(answers.answers([Self.question(["september"])]))
	}
}
