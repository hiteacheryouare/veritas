import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Which transaction already in a loan's account this payment is, when more than one could be (LN-5.8).
struct LoanSidePicker: View {
	let question: LoanSideQuestion
	@Binding var answers: LoanSideAnswers
	let format: MoneyFormat

	private var title: String { BillWords.whichTransaction(in: question.loanName) }

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			Text(title)
				.fixedSize(horizontal: false, vertical: true)
			Picker(title, selection: $answers[question]) {
				Text(BillWords.chooseTransaction).tag(LoanSideAnswers.Pick?.none)
				ForEach(question.choices, id: \.id) { choice in
					Text(label(choice)).tag(LoanSideAnswers.Pick?.some(.existing(choice.id)))
				}
				Divider()
				Text(BillWords.noneOfThese).tag(LoanSideAnswers.Pick?.some(.addNew))
			}
			.formPicker(upTo: 440)
			.accessibilityIdentifier("loanSide.\(question.loanAccountId)")
		}
		.font(.text(.body))
	}

	private func label(_ choice: LoanSideChoice) -> String {
		[choice.payee, BillWords.day(choice.date), format.amount(abs(choice.amount))].compactMap(\.self).joined(separator: ", ")
	}
}
