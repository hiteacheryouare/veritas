import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// The Monte Carlo card's one-off withdrawals, one section each.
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
			ConfigSection(CardWords.lumpSumName(settings.lumpSums[index], index: index)) {
				LumpSumRows(lumpSum: binding(at: index), index: index, settings: settings, style: style) {
					settings.lumpSums.remove(at: index)
					rows.remove(at: index)
				}
			}
			.id(rows.id(at: index))
		}
		SectionHeader("One-off withdrawals")
			.onChange(of: settings.lumpSums.count) { rows.match(count: settings.lumpSums.count) }
		Button("Add One-Off Withdrawal", systemImage: "plus") {
			settings.lumpSums.append(settings.newLumpSum)
			rows.append()
		}
		.buttonStyle(.secondary)
		.accessibilityIdentifier("widgetConfig.lumpSums.add")
		Text("Each one is taken at the age you set, on top of that year's spending, and if the pots can't fund it, the plan fails. The amount is what you receive after tax, in today's money, and neither a withdrawal rule nor the minimum spending changes it.")
			.font(.text(.caption))
			.foregroundStyle(.textSecondary)
			.fixedSize(horizontal: false, vertical: true)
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

	@State private var showsMore = false

	var body: some View {
		LabeledRow("Name") {
			TextField("Name", text: $lumpSum.name, prompt: Text(CardWords.lumpSumName(lumpSum, index: index)))
				.veritasField()
				.labelsHidden()
				.frame(width: 200)
				.accessibilityIdentifier("widgetConfig.lumpSum.name")
		}
		ConfigDivider()
		LabeledRow("Age") {
			Stepper(value: Binding(get: { lumpSum.age }, set: { lumpSum.age = $0.rounded() }), in: ages, step: 1) {
				Text(CardWords.number(lumpSum.age))
			}
			.accessibilityIdentifier("widgetConfig.lumpSum.age")
		}
		ConfigDivider()
		LabeledRow("Amount after tax") {
			CoreAmountField(amount: lumpSum.amount, style: style) { lumpSum.amount = $0 }
		}
		ConfigDivider()
		MoreOptions(identifier: "widgetConfig.lumpSum.more.\(index)", isExpanded: $showsMore) {
			VStack(spacing: 0) {
				LabeledRow("Taken from") {
					Picker("Taken from", selection: $lumpSum.sourcePotId) {
						Text(CardWords.followWithdrawalOrder).tag(String?.none)
						ForEach(settings.sourceChoices, id: \.id) { choice in
							Text(choice.label).tag(String?.some(choice.id))
						}
					}
					.formPicker()
					.accessibilityIdentifier("widgetConfig.lumpSum.source")
				}
				ConfigDivider()
				if settings.usesTaxBands {
					PercentField(title: "Taxable portion", value: $lumpSum.taxableFraction, limit: 1)
				} else {
					PercentField(title: "Tax", value: $lumpSum.taxRate, limit: settings.maxTaxRate)
				}
				ConfigDivider()
				LabeledRow("Adjust by inflation") {
					Toggle("Adjust by inflation", isOn: $lumpSum.adjustsWithInflation)
						.labelsHidden()
				}
			}
		}
		.padding(.horizontal, Spacing.s4)
		.padding(.vertical, Spacing.s2)
		if let warning = settings.warning(for: lumpSum) {
			Label {
				Text(warning)
			} icon: {
				Image(systemName: "exclamationmark.triangle")
					.imageScale(.small)
			}
			.font(.text(.caption))
			.foregroundStyle(.moneyLow)
			.padding(.horizontal, Spacing.s4)
			.padding(.vertical, Spacing.s2)
		}
		Button("Remove", systemImage: "trash", role: .destructive) { if !NSEvent.isRepeatClick() { remove() } }
			.buttonStyle(.destructive)
			.padding(Spacing.s3)
			.accessibilityIdentifier("widgetConfig.lumpSum.remove")
	}
}

/// A share from 0 to `limit`, typed and shown as a percent.
private struct PercentField: View {
	let title: String
	@Binding var value: Double
	let limit: Double

	var body: some View {
		LabeledRow(title) {
			TextField(title, value: Binding(get: { value }, set: { value = min(limit, max(0, $0)) }), format: .percent.precision(.fractionLength(0...2)))
				.veritasField()
				.labelsHidden()
				.multilineTextAlignment(.trailing)
				.frame(width: 90)
		}
	}
}

/// A titled card of rows for the settings of one thing in a list.
struct ConfigSection<Content: View>: View {
	let title: String?
	@ViewBuilder let content: Content

	init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
		self.title = title
		self.content = content()
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			if let title { SectionHeader(title) }
			GroupedRows { content }
		}
	}
}

struct ConfigDivider: View {
	var body: some View {
		Divider().overlay(Color.separator).padding(.leading, Spacing.s4)
	}
}
