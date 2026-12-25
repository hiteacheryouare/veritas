import SwiftUI
import VeritasDesign
import VeritasKit

/// Settings › Magic Money: the app-wide opt-in, off by default (R-AI-1).
struct AssistantSettingsView: View {
	static let toggleTitle = "Let Mo Nee answer questions about your budget"
	static let scope = "Mo Nee can see reports, budgets, accounts, goals and tax totals."

	@Bindable var settings: AssistantSettings

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			GroupedRows {
				LabeledRow(Self.toggleTitle) {
					Toggle(Self.toggleTitle, isOn: $settings.isOn)
						.toggleStyle(.switch).veritasToggle()
						.labelsHidden()
						.disabled(!settings.canTurnOn)
						.accessibilityIdentifier("settings.assistant")
				}
				.settingsTarget("assistant.toggle")
			}
			VStack(alignment: .leading, spacing: Spacing.s1) {
				Text(Self.scope)
					.foregroundStyle(.textSecondary)
				if let explanation = settings.availability?.explanation {
					Text(explanation)
						.foregroundStyle(.textPrimary)
						.accessibilityIdentifier("settings.assistant.unavailable")
				}
			}
			.font(.text(.caption))
			.padding(.horizontal, Spacing.s4)
		}
		.padding(Spacing.s5)
		.frame(maxWidth: 640, alignment: .leading)
		.frame(maxWidth: .infinity, alignment: .leading)
		.onAppear { settings.refresh() }
	}
}
