import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// "What drives this forecast?", as Actual's report page shows it under the
/// balance forecast: the four figures that add up to the ending balance,
/// then the scheduled inflows and outflows, largest first. Every amount is
/// in the neutral tone, as in Actual: a bill to come isn't overspending, and
/// the sign already says which way it goes. Each row opens its bill.
struct ForecastContributorsPanel: View {
	let contributors: ForecastCardContributors
	let format: MoneyFormat
	let openBill: (String) -> Void

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			VStack(alignment: .leading, spacing: Spacing.s1) {
				Text(CardWords.contributorsHeading)
					.font(.text(.body, weight: .semibold))
					.accessibilityAddTraits(.isHeader)
				Text(CardWords.contributorsNote)
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
					.fixedSize(horizontal: false, vertical: true)
			}
			HStack(alignment: .top, spacing: Spacing.s6) {
				figure(CardWords.openingBalance, contributors.opening)
				figure(CardWords.recordedNet, contributors.recorded)
				figure(CardWords.scheduledNet, contributors.scheduled)
				figure(CardWords.endingBalance, contributors.ending)
			}
			ViewThatFits(in: .horizontal) {
				HStack(alignment: .top, spacing: Spacing.s5) { tables }
				VStack(alignment: .leading, spacing: Spacing.s4) { tables }
			}
			if contributors.internalTransfers > 0 {
				Text(CardWords.internalTransfers(contributors.internalTransfers))
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
			}
		}
		.padding(Spacing.s4)
		.background(.surfaceGrouped, in: .rect(cornerRadius: Radius.section))
		.overlay { RoundedRectangle(cornerRadius: Radius.section).strokeBorder(Color.edgeGrouped) }
		.accessibilityElement(children: .contain)
		.accessibilityIdentifier("forecast.contributors")
	}

	@ViewBuilder private var tables: some View {
		ContributorTable(title: CardWords.scheduledInflows, side: contributors.inflows, shown: Int(contributors.rowsShown), format: format, openBill: openBill)
		ContributorTable(title: CardWords.scheduledOutflows, side: contributors.outflows, shown: Int(contributors.rowsShown), format: format, openBill: openBill)
	}

	private func figure(_ label: String, _ amount: Int64) -> some View {
		VStack(alignment: .leading, spacing: 4) {
			Text(label)
				.font(.text(.caption))
				.foregroundStyle(.textSecondary)
			PanelAmount(amount: amount, format: format)
		}
		.accessibilityElement(children: .combine)
	}
}

/// One side of the panel: the core's `rowsShown` largest schedules, then the
/// rest rolled into one line until Show all, and the side's total.
private struct ContributorTable: View {
	let title: String
	let side: ForecastCardContributorSide
	let shown: Int
	let format: MoneyFormat
	let openBill: (String) -> Void
	@State private var showsAll = false

	private var rows: [ForecastCardContributor] {
		showsAll ? side.rows : Array(side.rows.prefix(shown))
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			Text(title)
				.font(.text(.body, weight: .semibold))
			Grid(alignment: .leading, horizontalSpacing: Spacing.s3, verticalSpacing: Spacing.s1) {
				GridRow {
					Text(CardWords.scheduleHeading)
					Text(CardWords.occurrencesHeading).gridColumnAlignment(.trailing)
					Text(CardWords.netAmountHeading).gridColumnAlignment(.trailing)
				}
				.font(.text(.caption))
				.foregroundStyle(.textTertiary)
				Divider().gridCellColumns(3)
				if side.rows.isEmpty {
					Text(CardWords.noContributions)
						.font(.text(.caption))
						.foregroundStyle(.textSecondary)
						.gridCellColumns(3)
				}
				ForEach(rows, id: \.scheduleId) { row in
					GridRow(alignment: .firstTextBaseline) {
						VStack(alignment: .leading, spacing: 2) {
							Button(CardWords.scheduleName(row.name)) { openBill(row.scheduleId) }
								.buttonStyle(.accentLink)
								.font(.text(.body, weight: .medium))
								.accessibilityIdentifier("forecast.contributor.\(row.scheduleId)")
							if row.isAccountless {
								tag(CardWords.noAccountAssigned)
							}
							if row.isTransfer {
								tag(CardWords.transferTag)
							}
						}
						Text(row.occurrences, format: .number)
							.font(.figures(.body))
						PanelAmount(amount: row.amount, format: format)
					}
					.accessibilityElement(children: .combine)
				}
				if !showsAll, let rest = side.rest {
					GridRow {
						Text(CardWords.otherSchedules(rest.schedules))
						Text(rest.occurrences, format: .number).font(.figures(.body))
						PanelAmount(amount: rest.amount, format: format)
					}
					.foregroundStyle(.textSecondary)
					.accessibilityElement(children: .combine)
				}
				Divider().gridCellColumns(3)
				GridRow {
					Text(CardWords.contributorsTotal)
						.font(.text(.body, weight: .semibold))
						.gridCellColumns(2)
					PanelAmount(amount: side.total, format: format, weight: .semibold)
				}
				.accessibilityElement(children: .combine)
			}
			if side.rest != nil {
				Button(showsAll ? CardWords.showTopFive : CardWords.showAllContributors) {
					showsAll.toggle()
				}
				.buttonStyle(.accentLink)
				.accessibilityIdentifier("forecast.contributors.showAll")
			}
		}
		.frame(minWidth: 280, maxWidth: .infinity, alignment: .leading)
	}

	private func tag(_ text: String) -> some View {
		Text(text)
			.font(.text(.caption))
			.foregroundStyle(.textSecondary)
	}
}

/// A panel amount in the neutral tone with Actual's sign: "+" before a
/// positive amount (`ForecastAmount.tsx`, `financial-with-sign`).
private struct PanelAmount: View {
	let amount: Int64
	let format: MoneyFormat
	var weight: Font.Weight = .medium

	var body: some View {
		Text(CardWords.withSign(amount, format: format))
			.font(.figures(.body, weight: weight))
			.monospacedDigit()
			.lineLimit(1)
			.fixedSize()
			.foregroundStyle(.textPrimary)
	}
}
