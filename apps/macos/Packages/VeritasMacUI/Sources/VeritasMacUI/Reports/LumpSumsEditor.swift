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
		ForEach(rows.rows.filter { settings.lumpSums.indices.contains($0.index) }) { row in
			let index = row.index
			ConfigSection(CardWords.lumpSumName(settings.lumpSums[index], index: index)) {
				LumpSumRows(lumpSum: binding(for: row.id), index: index, settings: settings, style: style) {
					settings.lumpSums.remove(at: index)
					rows.remove(at: index)
				}
			}
		}
		SectionHeader("One-off withdrawals")
			.onChange(of: settings.lumpSums.count) { rows.match(count: settings.lumpSums.count) }
		Button("Add One-Off Withdrawal", systemImage: "plus") {
			settings.lumpSums.append(settings.newLumpSum)
			rows.append()
		}
		.buttonStyle(.secondary)
		.accessibilityIdentifier("widgetConfig.lumpSums.add")
		Text("Each one is taken at the age you set, on top of that year's spending, and the plan fails if the pots can't fund it. Amounts are in today's money, and neither a withdrawal rule nor the minimum spending floor changes them.")
			.font(.text(.caption))
			.foregroundStyle(.textSecondary)
			.fixedSize(horizontal: false, vertical: true)
	}

	private func binding(for id: UUID) -> Binding<MonteCarloLumpSum> {
		Binding {
			rows.index(of: id).flatMap { settings.lumpSums[safe: $0] } ?? settings.newLumpSum
		} set: { edited in
			guard let index = rows.index(of: id), settings.lumpSums.indices.contains(index) else { return }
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
					PercentField(title: "Taxable portion", value: $lumpSum.taxableFraction, style: style)
				} else {
					PercentField(title: "Tax", value: $lumpSum.taxRate, style: style)
				}
				ConfigDivider()
				LabeledRow("Adjust for inflation") {
					Toggle("Adjust for inflation", isOn: $lumpSum.adjustsWithInflation)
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

/// A share, typed and shown as a percent. The core says when it's more than the plan allows.
private struct PercentField: View {
	let title: String
	@Binding var value: Double
	let style: NumberStyle

	var body: some View {
		LabeledRow(title) {
			NumberField(title, fraction: value, style: style) { value = $0 }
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
