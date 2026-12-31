import SwiftUI
import VeritasDesign
import VeritasKit

/// A loan's terms (R-DEBT-1), each optional.
struct LoanTermsRows: View {
	@Bindable var terms: LoanTermsModel
	@State private var showsMore = false
	@FocusState private var isRateFocused: Bool

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			GroupedRows {
				CaptionedRow(InterestWords.interestRate, caption: InterestWords.notTheApr) {
					RateField(title: InterestWords.interestRate, text: $terms.rateText, identifier: "loan.rate", isFocused: $isRateFocused)
				}
				Divider()
				CaptionedRow(InterestWords.payment, caption: InterestWords.paymentCaption) {
					AmountTextField(field: terms.payment, takesFocus: false)
						.frame(width: 120)
						.accessibilityIdentifier("loan.payment")
				}
			}
			if let warning = terms.rateWarning {
				WarningLine(warning)
					.accessibilityIdentifier("loan.rateWarning")
					.revealsInDialog("loan.rateWarning")
			}
			MoreOptions(identifier: "loan.more", isExpanded: $showsMore) {
				GroupedRows {
					LabeledRow("Payment day") {
						Picker("Payment day", selection: $terms.paymentDay) {
							Text("None").tag(UInt8?.none)
							ForEach(1...31, id: \.self) { day in Text("\(day)").tag(UInt8?.some(UInt8(day))) }
						}
						.formPicker()
						.accessibilityIdentifier("loan.day")
					}
					Divider()
					LabeledRow("Lender") {
						TextField("Lender", text: $terms.lender)
							.labelsHidden()
							.multilineTextAlignment(.trailing)
							.textFieldStyle(.plain)
							.frame(width: 220)
							.accessibilityIdentifier("loan.lender")
					}
				}
			}
		}
		.motion(.settle, value: terms.rateWarning != nil)
		.containerIdentifier("loan.terms")
	}
}
