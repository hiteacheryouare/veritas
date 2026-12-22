import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// CSV-10: rows of this import that look like the two halves of a transfer.
/// Nothing is ticked for the user, and a pair left alone stays two ordinary rows.
struct CsvPairsStep: View {
	@Bindable var model: CsvImportModel

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			Text(CsvWords.possiblePairs(model.pairs.count)).accessibilityIdentifier("csv.pairs.found")
			Text(CsvWords.pairsIntro).foregroundStyle(.textSecondary)
			GroupedRows {
				ForEach(Array(model.pairs.enumerated()), id: \.element.first.transactionId) { position, pair in
					if position > 0 { Divider().padding(.leading, Spacing.s4) }
					PairRow(model: model, pair: pair, index: position)
				}
			}
		}
	}
}

private struct PairRow: View {
	let model: CsvImportModel
	let pair: CsvTransferPair
	let index: Int

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			HStack(alignment: .firstTextBaseline, spacing: Spacing.s3) {
				Toggle(isOn: Binding(get: { model.selectedPairs.contains(CsvImportModel.key(pair)) }, set: { _ in model.togglePair(pair) })) {
					Text(CsvWords.pairLine(pair, format: model.format))
				}
				.toggleStyle(.checkbox).veritasToggle()
				.accessibilityIdentifier("csv.pair.\(index)")
				Spacer(minLength: Spacing.s3)
				Text(CsvWords.pairDates(pair)).foregroundStyle(.textSecondary)
				Button("Mark as Move Money") { Task { await model.makeTransfer(pair) } }
					.buttonStyle(.ghost)
					.accessibilityIdentifier("csv.pair.\(index).make")
			}
			if let message = pair.message {
				Text(message).font(.text(.caption)).foregroundStyle(.textSecondary)
					.accessibilityIdentifier("csv.pair.\(index).message")
			}
			if pair.marked {
				Text(CsvWords.markedByFile).font(.text(.caption)).foregroundStyle(.textSecondary)
			}
		}
		.font(.text(.body))
		.padding(.horizontal, Spacing.s4)
		.padding(.vertical, Spacing.s2)
	}
}
