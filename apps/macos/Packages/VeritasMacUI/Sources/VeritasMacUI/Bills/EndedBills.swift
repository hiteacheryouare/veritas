import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// One-time bills that have run and ended bills, behind a disclosure that
/// starts closed and stays as the user left it.
struct EndedBills: View {
	let bills: [BillSummary]
	let model: BillsModel
	@AppStorage("billsEndedExpanded") private var isExpanded = false

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			Button {
				Motion.perform(.fast) { isExpanded.toggle() }
			} label: {
				HStack(spacing: Spacing.s1) {
					Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
						.imageScale(.small)
						.font(.text(.caption, weight: .semibold))
						.foregroundStyle(.textTertiary)
						.frame(width: 12)
					SectionTitle(BillWords.ended)
						.fixedSize()
					Text("\(bills.count)")
						.font(.figures(.body))
						.foregroundStyle(.textSecondary)
				}
				.contentShape(.rect)
			}
			.buttonStyle(.plain)
			.accessibilityLabel("\(BillWords.ended), \(bills.count)")
			.accessibilityValue(isExpanded ? "expanded" : "collapsed")
			.accessibilityIdentifier("bills.ended")
			if isExpanded {
				BillLane("", id: "bills.endedCards", items: bills, itemID: \.id) { bill in
					StoppedBillCard(bill: bill, model: model)
				}
				.motionTransition(.reveal)
			}
		}
		.motion(.fast, value: isExpanded)
	}
}
