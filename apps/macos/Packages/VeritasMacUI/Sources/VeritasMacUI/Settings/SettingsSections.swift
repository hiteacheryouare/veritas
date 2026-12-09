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

	private var celebrateTitle: String { SettingsCatalog.celebrateTitle(format: model.format) }

	var body: some View {
		GroupedRows {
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
