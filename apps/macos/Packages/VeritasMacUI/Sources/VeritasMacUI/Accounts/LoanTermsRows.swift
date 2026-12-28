import SwiftUI
import VeritasDesign
import VeritasKit

/// A loan's terms (R-DEBT-1), each optional.
struct LoanTermsRows: View {
	@Bindable var terms: LoanTermsModel
	@State private var showsMore = false

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			GroupedRows {
				LabeledRow("Interest rate") {
					HStack(spacing: Spacing.s1) {
						TextField("Rate", text: $terms.rateText)
							.labelsHidden()
							.multilineTextAlignment(.trailing)
							.textFieldStyle(.plain)
							.font(.figures(.body))
							.frame(width: 80)
							.accessibilityIdentifier("loan.rate")
						Text("%").foregroundStyle(.textSecondary)
					}
				}
				Divider()
				LabeledRow("Payment") {
					AmountTextField(field: terms.payment, takesFocus: false) { _ in }
						.frame(width: 120)
						.accessibilityIdentifier("loan.payment")
				}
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
		.containerIdentifier("loan.terms")
	}
}
