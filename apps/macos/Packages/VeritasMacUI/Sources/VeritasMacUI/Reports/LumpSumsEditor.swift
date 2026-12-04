import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// The Monte Carlo card's one-off withdrawals, one section each, as Actual's
/// editor lists them (`MonteCarloLumpSums.tsx`).
struct LumpSumsEditor: View {
	@Binding var settings: MonteCarloSettings
	let style: NumberStyle
	/// A lump sum added here has no id until the core gives it one on save,
	/// so each row keeps a view-only identity of its own.
	@State private var rows: RowIdentities

	init(settings: Binding<MonteCarloSettings>, style: NumberStyle) {
		_settings = settings
		self.style = style
		_rows = State(initialValue: RowIdentities(count: settings.wrappedValue.lumpSums.count))
	}

	var body: some View {
		ForEach(Array(settings.lumpSums.indices), id: \.self) { index in
			Section(CardWords.lumpSumName(settings.lumpSums[index], index: index)) {
				LumpSumRows(lumpSum: binding(at: index), index: index, settings: settings, style: style) {
					settings.lumpSums.remove(at: index)
					rows.remove(at: index)
				}
			}
			.id(rows.id(at: index))
		}
		Section {
			Button("Add one-off withdrawal", systemImage: "plus") {
				settings.lumpSums.append(settings.newLumpSum)
				rows.append()
			}
			.accessibilityIdentifier("widgetConfig.lumpSums.add")
		} header: {
			Text("One-off withdrawals")
				.onChange(of: settings.lumpSums.count) { rows.match(count: settings.lumpSums.count) }
		} footer: {
			Text("Taken at an age, on top of that year's spending. The amount is what you receive after tax, in today's money. A withdrawal rule and the minimum spending never change it, and one the pots can't fund fails the plan.")
				.font(.text(.caption))
				.foregroundStyle(.textSecondary)
		}
	}

	private func binding(at index: Int) -> Binding<MonteCarloLumpSum> {
		Binding {
			settings.lumpSums.indices.contains(index) ? settings.lumpSums[index] : settings.newLumpSum
		} set: { edited in
			guard settings.lumpSums.indices.contains(index) else { return }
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
			CoreAmountField(amount: lumpSum.amount, style: style) { lumpSum.amount = $0 }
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
			PercentField(title: "Tax", value: $lumpSum.taxRate, limit: settings.maxTaxRate)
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
