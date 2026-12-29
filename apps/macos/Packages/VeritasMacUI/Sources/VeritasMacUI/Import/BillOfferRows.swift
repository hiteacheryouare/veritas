import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Under a new row that could pay a bill: whether it does, and what becomes of what it leaves (LN-5.8).
struct BillOfferRows: View {
	let row: ImportPreviewRow
	@Binding var answers: ImportBillAnswers
	let format: MoneyFormat

	private var isIncome: Bool { row.amount > 0 }

	var body: some View {
		if let offer = row.billOffer {
			VStack(alignment: .leading, spacing: Spacing.s2) {
				Toggle(BillWords.offer(offer, isIncome: isIncome), isOn: Binding(get: { answers.takes(row) }, set: { answers.take(row, $0) }))
					.toggleStyle(.checkbox).veritasToggle()
					.accessibilityIdentifier("import.bill.\(row.index)")
				if answers.takes(row) {
					VStack(alignment: .leading, spacing: Spacing.s2) {
						if let short = offer.short {
							let title = BillWords.theOther(format.amount(short))
							HStack(alignment: .firstTextBaseline, spacing: Spacing.s2) {
								Text(title)
								BillRestPicker(rest: Binding(get: { answers.rest(row) }, set: { answers.setRest($0, for: row) }), isIncome: isIncome, title: title, identifier: "import.bill.\(row.index).rest")
							}
						}
						ForEach(offer.asks, id: \.loanAccountId) { question in
							LoanSidePicker(question: question, answers: $answers[sides: row], format: format)
						}
					}
					.padding(.leading, Spacing.s5)
				}
			}
			.padding(.leading, Spacing.s5)
			.motion(.settle, value: answers.takes(row))
		}
	}
}
