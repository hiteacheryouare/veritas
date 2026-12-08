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
						ForEach(preview.losses, id: \.self) { line in
							Text(line).font(.text(.caption)).foregroundStyle(.textSecondary)
						}
					}
					.fixedSize(horizontal: false, vertical: true)
					.accessibilityIdentifier("ynab.losses")
				}
				if let text = preview.paymentText {
					VStack(alignment: .leading, spacing: Spacing.s2) {
						Text(YnabWords.paymentReviewHeading).font(.text(.body, weight: .semibold))
						Text(text).foregroundStyle(.textSecondary)
						ForEach(preview.paymentReview, id: \.category) { review in
							Text("\(review.category): \(model.format.currency(review.total))").font(.text(.caption))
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
