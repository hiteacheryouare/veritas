import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// YNAB-8 and YNAB-10: the plan before anything is written, then what the import
/// leaves out and the figures that don't match YNAB's own.
struct YnabReviewStep: View {
	@Bindable var model: YnabImportModel

	var body: some View {
		if let preview = model.preview {
			VStack(alignment: .leading, spacing: Spacing.s4) {
				VStack(alignment: .leading, spacing: Spacing.s1) {
					ForEach(YnabWords.planLines(preview.summary, format: model.format), id: \.self) { Text($0) }
				}
				.accessibilityIdentifier("ynab.plan")
				if !preview.losses.isEmpty {
					VStack(alignment: .leading, spacing: Spacing.s1) {
						ForEach(Array(preview.losses.enumerated()), id: \.offset) { _, line in
							Text(line).font(.text(.caption)).foregroundStyle(.textSecondary)
						}
					}
					.fixedSize(horizontal: false, vertical: true)
					.accessibilityIdentifier("ynab.losses")
				}
				YnabRefusedRows(model: model)
				if !model.accountWarnings.isEmpty {
					VStack(alignment: .leading, spacing: Spacing.s1) {
						ForEach(Array(model.accountWarnings.enumerated()), id: \.offset) { _, line in
							Text(line).font(.text(.caption)).foregroundStyle(.textSecondary)
						}
					}
					.fixedSize(horizontal: false, vertical: true)
					.accessibilityIdentifier("ynab.accountWarnings")
				}
				if let text = preview.paymentText {
					VStack(alignment: .leading, spacing: Spacing.s2) {
						Text(YnabWords.paymentReviewHeading).font(.text(.body, weight: .semibold))
						Text(text).foregroundStyle(.textSecondary)
						ForEach(Array(preview.paymentReview.enumerated()), id: \.offset) { _, review in
							Text("\(review.category): \(model.format.currency(review.total))").font(.text(.caption))
							ForEach(Array(YnabWords.paymentMonths(review, format: model.format).enumerated()), id: \.offset) { _, line in
								Text(line).font(.text(.caption)).foregroundStyle(.textSecondary).padding(.leading, Spacing.s3)
							}
						}
					}
					.accessibilityIdentifier("ynab.paymentReview")
				}
				if !preview.findings.isEmpty {
					VStack(alignment: .leading, spacing: Spacing.s2) {
						Text(YnabWords.findingsHeading).font(.text(.body, weight: .semibold))
						ForEach(Array(preview.findings.enumerated()), id: \.offset) { _, finding in
							Text(YnabWords.findingLine(finding, format: model.format)).font(.text(.caption)).foregroundStyle(.textSecondary)
						}
						if let more = YnabWords.moreFindings(shown: preview.findings.count, total: preview.findingCount) {
							Text(more).font(.text(.caption)).foregroundStyle(.textSecondary)
						}
					}
					.accessibilityIdentifier("ynab.findings")
				}
			}
		}
	}
}

/// IMP-9 L1: the first rows the reader refused, by row number and reason.
struct YnabRefusedRows: View {
	let model: YnabImportModel

	var body: some View {
		if !model.refusedRows.isEmpty {
			VStack(alignment: .leading, spacing: Spacing.s2) {
				Text(YnabWords.refusedHeading).font(.text(.body, weight: .semibold))
				ForEach(model.refusedRows, id: \.number) { refusal in
					Text(YnabWords.refusalLine(refusal)).font(.text(.caption)).foregroundStyle(.textSecondary)
				}
				if let more = YnabWords.moreRefused(shown: model.refusedRows.count, total: model.preview?.summary.refused ?? 0) {
					Text(more).font(.text(.caption)).foregroundStyle(.textSecondary)
				}
			}
			.accessibilityIdentifier("ynab.refused")
		}
	}
}
