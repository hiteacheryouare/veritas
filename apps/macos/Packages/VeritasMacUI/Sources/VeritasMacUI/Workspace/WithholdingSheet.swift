import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// The offer after a gross paycheck is added (docs/finance/to-budget.md
/// TB-12.5): the envelopes it spent from and what Assign would write.
struct WithholdingSheet: View {
	let model: WithholdingModel

	var body: some View {
		TakeoverDialog("Assign withholding", onClose: { model.decline() }) {
			VStack(alignment: .leading, spacing: Spacing.s4) {
				Text(model.title)
					.font(.text(.heading, weight: .semibold))
					.fixedSize(horizontal: false, vertical: true)
					.accessibilityIdentifier("withholding.title")
				Explainer("Taxes and deductions came out of this paycheck, and their envelopes may be short. Assign covers each shortfall from To Budget, up to what To Budget has.")
				ViewThatFits(in: .vertical) {
					rows
					ScrollView { rows }
				}
				.frame(maxHeight: 320)
				Text(model.toBudgetAfter)
					.font(.text(.body))
					.accessibilityIdentifier("withholding.toBudgetAfter")
				if let notice = model.notice {
					Text(notice)
						.font(.text(.caption))
						.foregroundStyle(.textSecondary)
						.fixedSize(horizontal: false, vertical: true)
						.accessibilityIdentifier("withholding.notice")
				}
			}
		} footer: {
			Button("Not Now", role: .cancel) { model.decline() }
				.buttonStyle(.secondary)
				.accessibilityIdentifier("withholding.notNow")
			Button("Assign") { Task { await model.assign() } }
				.buttonStyle(.primary)
				.keyboardShortcut(.defaultAction)
				.accessibilityIdentifier("withholding.assign")
		}
		.containerIdentifier("sheet.withholding")
	}

	private var rows: some View {
		GroupedRows {
			ForEach(model.offer.rows, id: \.categoryId) { row in
				HStack(spacing: Spacing.s3) {
					Text(WithholdingWords.name(row))
						.lineLimit(1)
					Spacer()
					if let short = WithholdingWords.short(row, format: model.format) {
						Text(short)
							.font(.text(.caption))
							.foregroundStyle(Color.moneyOverspent)
					}
					Text(model.format.currency(row.amount))
						.monospacedDigit()
				}
				.padding(.horizontal, Spacing.s4)
				.frame(minHeight: Size.row)
				.accessibilityElement(children: .ignore)
				.accessibilityLabel(WithholdingWords.line(row, format: model.format))
				.accessibilityIdentifier("withholding.row.\(row.categoryId)")
				if row.categoryId != model.offer.rows.last?.categoryId { Divider() }
			}
		}
	}
}
