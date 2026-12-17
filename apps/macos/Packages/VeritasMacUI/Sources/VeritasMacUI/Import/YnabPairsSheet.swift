import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// After a YNAB import: rows that look like the two halves of a transfer
/// (YNAB-7.4). Ticked pairs are linked, and a pair left alone stays two ordinary rows.
struct YnabPairsSheet: View {
	@Bindable var model: YnabPairsModel
	@Environment(\.dismiss) private var dismiss

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s4) {
			VStack(alignment: .leading, spacing: Spacing.s1) {
				Text(YnabWords.pairsHeading).font(.text(.title, weight: .semibold))
				Text(CsvWords.possiblePairs(model.pairs.count)).accessibilityIdentifier("ynab.pairs.found")
				Text(YnabWords.pairsIntro).foregroundStyle(.textSecondary)
			}
			if let problem = model.problem {
				ProblemNote(text: problem).accessibilityIdentifier("ynab.pairs.problem")
			}
			ScrollView {
				GroupedRows {
					ForEach(Array(model.pairs.enumerated()), id: \.element.first.transactionId) { position, pair in
						if position > 0 { Divider().padding(.leading, Spacing.s4) }
						row(pair, index: position)
					}
				}
			}
			.frame(height: 320)
			HStack {
				Spacer()
				Button(YnabWords.leaveAsTheyAre) { model.finish() }
					.buttonStyle(.secondary)
					.keyboardShortcut(.cancelAction)
					.accessibilityIdentifier("ynab.pairs.leave")
				Button(YnabWords.makeSelected) { Task { await model.makeSelected() } }
					.buttonStyle(.primary)
					.keyboardShortcut(.defaultAction)
					.disabled(!model.canMake)
					.accessibilityIdentifier("ynab.pairs.make")
			}
		}
		.padding(Spacing.s5)
		.frame(width: 720)
		.onChange(of: model.isFinished) { _, finished in
			if finished { dismiss() }
		}
		.containerIdentifier("sheet.ynabPairs")
	}

	private func row(_ pair: CsvTransferPair, index: Int) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			HStack(alignment: .firstTextBaseline, spacing: Spacing.s3) {
				Toggle(isOn: Binding(get: { model.selected.contains(YnabPairsModel.key(pair)) }, set: { _ in model.toggle(pair) })) {
					Text(CsvWords.pairLine(pair, format: model.format))
				}
				.toggleStyle(.checkbox)
				.accessibilityIdentifier("ynab.pair.\(index)")
				Spacer(minLength: Spacing.s3)
				Text(CsvWords.pairDates(pair)).foregroundStyle(.textSecondary)
				Button("Make transfer") { Task { await model.makeOne(pair) } }
					.buttonStyle(.secondary)
					.accessibilityIdentifier("ynab.pair.\(index).make")
			}
			if let message = pair.message {
				Text(message).font(.text(.caption)).foregroundStyle(.textSecondary)
			}
		}
		.font(.text(.body))
		.padding(.horizontal, Spacing.s4)
		.padding(.vertical, Spacing.s2)
	}
}
