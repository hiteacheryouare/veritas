import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// The Monte Carlo card's one-off withdrawals, one section each, as Actual's
/// editor lists them (`MonteCarloLumpSums.tsx`).
struct LumpSumsEditor: View {
	@Binding var settings: MonteCarloSettings
	let style: NumberStyle

	var body: some View {
		ForEach(Array(settings.lumpSums.enumerated()), id: \.element.id) { index, lumpSum in
			Section(CardWords.lumpSumName(lumpSum, index: index)) {
				LumpSumRows(lumpSum: binding(for: lumpSum.id), index: index, settings: settings, style: style) {
					settings.lumpSums.removeAll { $0.id == lumpSum.id }
				}
			}
		}
		Section {
			Button("Add one-off withdrawal", systemImage: "plus") {
				settings.lumpSums.append(settings.addedLumpSum())
			}
			.accessibilityIdentifier("widgetConfig.lumpSums.add")
		} header: {
			Text("One-off withdrawals")
		} footer: {
			Text("Taken at an age, on top of that year's spending. The amount is what you receive after tax, in today's money. A withdrawal rule and the minimum spending never change it, and one the pots can't fund fails the plan.")
				.font(.text(.caption))
				.foregroundStyle(.textSecondary)
		}
	}

	private func binding(for id: String) -> Binding<MonteCarloLumpSum> {
		Binding {
			settings.lumpSums.first { $0.id == id } ?? settings.addedLumpSum(id: id)
		} set: { edited in
			guard let index = settings.lumpSums.firstIndex(where: { $0.id == id }) else { return }
			settings.lumpSums[index] = edited
		}
	}
}

private struct LumpSumRows: View {
	@Binding var lumpSum: MonteCarloLumpSum
	let index: Int
	let settings: MonteCarloSettings
	let style: NumberStyle
	let remove: () -> Void

	private var ages: ClosedRange<Double> {
		settings.currentAge...max(settings.currentAge, settings.lastAge)
	}

	var body: some View {
		TextField("Name", text: $lumpSum.name, prompt: Text(CardWords.lumpSumName(lumpSum, index: index)))
			.accessibilityIdentifier("widgetConfig.lumpSum.name")
		Stepper(value: Binding(get: { lumpSum.age }, set: { lumpSum.age = $0.rounded() }), in: ages, step: 1) {
			LabeledContent("Age", value: CardWords.number(lumpSum.age))
		}
		.accessibilityIdentifier("widgetConfig.lumpSum.age")
		LabeledContent("Amount after tax") {
			CoreAmountField(amount: lumpSum.amount, style: style) { lumpSum.amount = max(0, $0) }
		}
		Picker("Taken from", selection: $lumpSum.sourcePotId) {
			Text(CardWords.followWithdrawalOrder).tag(String?.none)
			ForEach(settings.sourceChoices, id: \.id) { choice in
				Text(choice.label).tag(String?.some(choice.id))
			}
		}
		.accessibilityIdentifier("widgetConfig.lumpSum.source")
		if settings.usesTaxBands {
			PercentField(title: "Taxable portion", value: $lumpSum.taxableFraction, limit: 1)
		} else {
			PercentField(title: "Tax", value: $lumpSum.taxRate, limit: 0.75)
		}
		Toggle("Adjust by inflation", isOn: $lumpSum.adjustsWithInflation)
		if let warning = settings.warning(for: lumpSum) {
			Label {
				Text(warning)
			} icon: {
				Image(systemName: "exclamationmark.triangle")
					.imageScale(.small)
			}
			.font(.text(.caption))
			.foregroundStyle(.moneyLow)
		}
		Button("Remove", systemImage: "trash", role: .destructive, action: remove)
			.accessibilityIdentifier("widgetConfig.lumpSum.remove")
	}
}

/// A share from 0 to `limit`, typed and shown as a percent.
private struct PercentField: View {
	let title: String
	@Binding var value: Double
	let limit: Double

	var body: some View {
		LabeledContent(title) {
			TextField(title, value: Binding(get: { value }, set: { value = min(limit, max(0, $0)) }), format: .percent.precision(.fractionLength(0...2)))
				.labelsHidden()
				.multilineTextAlignment(.trailing)
				.frame(width: 90)
		}
	}
}
