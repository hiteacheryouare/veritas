import SwiftUI
import VeritasDesign
import VeritasKit

private extension View {
	func settingsPage() -> some View {
		padding(Spacing.s5)
			.frame(maxWidth: 640, alignment: .leading)
			.frame(maxWidth: .infinity, alignment: .leading)
	}
}

struct BudgetBehaviorSettingsView: View {
	@Bindable var model: WorkspaceModel
	@AppStorage(ToBudgetCelebration.storageKey) private var celebrates = true
	@State private var currencies: [CurrencyOption] = []

	private var celebrateTitle: String { SettingsCatalog.celebrateTitle(format: model.format) }

	private var currencyCode: String { model.overview?.currencyCode ?? "" }

	private var currencyChoices: [CurrencyOption] {
		let none = CurrencyOption(code: "", name: "None", symbol: "", numberStyle: .commaDot)
		let listed = currencies.filter { !$0.code.isEmpty }
		return [none] + (listed.isEmpty && !currencyCode.isEmpty ? [CurrencyOption(code: currencyCode, name: currencyCode, symbol: "", numberStyle: .commaDot)] : listed)
	}

	var body: some View {
		GroupedRows {
			LabeledRow("Currency") {
				Picker("Currency", selection: Binding(get: { currencyCode }, set: { code in Task { await model.setCurrency(code) } })) {
					ForEach(currencyChoices) { currency in
						Text(currency.menuTitle).tag(currency.code)
					}
				}
				.labelsHidden()
				.fixedSize()
				.disabled(model.readOnly != nil)
				.accessibilityIdentifier("settings.currency")
			}
			.settingsTarget("budget.currency")
			Divider().padding(.leading, Spacing.s4)
			LabeledRow(celebrateTitle) {
				Toggle(celebrateTitle, isOn: $celebrates)
					.toggleStyle(.switch)
					.labelsHidden()
					.help("With Reduce Motion on, the card changes and nothing else moves.")
					.accessibilityIdentifier("settings.celebrate")
			}
			.settingsTarget("budget.celebrate")
			Divider().padding(.leading, Spacing.s4)
			LabeledRow("Show hidden envelopes") {
				Toggle("Show hidden envelopes", isOn: $model.showsHiddenEnvelopes)
					.toggleStyle(.switch)
					.labelsHidden()
					.accessibilityIdentifier("settings.showHidden")
			}
			.settingsTarget("budget.hidden")
		}
		.settingsPage()
		.task { currencies = await model.currencyOptions() }
	}
}

struct LayoutSettingsView: View {
	let model: WorkspaceModel

	var body: some View {
		GroupedRows {
			LabeledRow("Dense rows") {
				Toggle("Dense rows", isOn: Binding(get: { model.isDense }, set: { _ in model.toggleDense() }))
					.toggleStyle(.switch)
					.labelsHidden()
					.disabled(!model.canToggleDense)
					.help(model.canToggleDense ? "Fit more envelopes on the Budget screen." : "Dense rows apply to the Budget screen.")
					.accessibilityIdentifier("settings.dense")
			}
			.settingsTarget("layout.dense")
		}
		.settingsPage()
	}
}

struct NudgesSettingsView: View {
	let model: WorkspaceModel
	@FocusedValue(\.tour) private var tour

	var body: some View {
		GroupedRows {
			LabeledRow("Tour of the Budget screen") {
				Button("Show tour") {
					guard let tour else { return }
					model.isSettingsShown = false
					Task { tour.replay(await model.tourBudget()) }
				}
				.disabled(tour == nil || model.phase != .open)
				.accessibilityIdentifier("settings.showTour")
			}
			.settingsTarget("nudges.tour")
		}
		.settingsPage()
	}
}

struct AdvancedSettingsView: View {
	let model: WorkspaceModel

	var body: some View {
		GroupedRows {
			LabeledRow("First-time hints and coach marks") {
				Button("Reset all hints") { model.resetAllHints() }
					.disabled(!model.canResetHints)
					.accessibilityIdentifier("settings.resetHints")
			}
			.settingsTarget("advanced.hints")
		}
		.settingsPage()
	}
}
