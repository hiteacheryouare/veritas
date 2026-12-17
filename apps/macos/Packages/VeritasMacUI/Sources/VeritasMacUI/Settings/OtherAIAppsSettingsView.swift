import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Settings › AI › Other AI apps: off for every budget until the person turns it on.
struct OtherAIAppsSettingsView: View {
	let model: WorkspaceModel

	var body: some View {
		if let bridge = model.bridge {
			Content(workspace: model, bridge: bridge)
		}
	}

	private struct Content: View {
		let workspace: WorkspaceModel
		@Bindable var bridge: BridgeModel
		@State private var names = BudgetNames.empty
		@State private var isConfirmingOff = false
		@State private var didCopy = false

		private var toggleTitle: String { "Let AI apps on this Mac read this budget" }

		var body: some View {
			VStack(alignment: .leading, spacing: Spacing.s3) {
				GroupedRows {
					LabeledRow(toggleTitle) {
						Toggle(toggleTitle, isOn: Binding(
							get: { bridge.isOn },
							set: { isOn in
								if isOn { Task { await bridge.turnOn() } } else { isConfirmingOff = true }
							}
						))
						.toggleStyle(.switch)
						.labelsHidden()
						.disabled(!bridge.canTurnOn || (bridge.isOn && !bridge.isEngaged))
						.accessibilityIdentifier("settings.bridge")
					}
					.settingsTarget("assistant.bridge")
				}
				if let reason = bridge.unavailableReason {
					Text(reason)
						.font(.text(.caption))
						.foregroundStyle(.textSecondary)
						.accessibilityIdentifier("settings.bridge.unavailable")
				}
				if bridge.isOn {
					SnapshotChoicesForm(choices: $bridge.choices, names: names, identifierPrefix: "settings.bridge")
						.frame(maxWidth: .infinity, alignment: .leading)
						.card()
					setup
					accessLog
				}
				if let problem = bridge.problem {
					ProblemNote(text: problem)
						.accessibilityIdentifier("settings.bridge.problem")
				}
			}
			.padding(Spacing.s5)
			.frame(maxWidth: 640, alignment: .leading)
			.frame(maxWidth: .infinity, alignment: .leading)
			.task { names = await workspace.budgetNames() }
			.task(id: bridge.isOn) {
				while bridge.isOn, !Task.isCancelled {
					bridge.refreshAccess()
					try? await Task.sleep(for: .seconds(3))
				}
			}
			.confirmationDialog("Turn off access for AI apps?", isPresented: $isConfirmingOff) {
				Button("Turn Off", role: .destructive) { Task { await bridge.turnOff() } }
					.accessibilityIdentifier("settings.bridge.confirmOff")
			} message: {
				Text("AI apps set up with this budget will stop finding it.")
			}
		}

		@ViewBuilder private var setup: some View {
			if let snippet = bridge.configSnippet {
				VStack(alignment: .leading, spacing: Spacing.s2) {
					Text("Paste this into the AI app's MCP settings.")
						.font(.text(.body))
					Text(snippet)
						.font(.mono(.caption))
						.textSelection(.enabled)
						.frame(maxWidth: .infinity, alignment: .leading)
						.padding(Spacing.s3)
						.background(.surfaceField, in: .rect(cornerRadius: Radius.field))
						.accessibilityIdentifier("settings.bridge.snippet")
					HStack {
						Button(didCopy ? "Copied" : "Copy") {
							SystemPasteboard().copy(snippet)
							didCopy = true
						}
						.buttonStyle(.secondary)
						.accessibilityIdentifier("settings.bridge.copy")
						Spacer()
					}
					Text("An AI app you connect can send what it reads to its company's servers.")
						.font(.text(.caption))
						.foregroundStyle(.textSecondary)
				}
				.frame(maxWidth: .infinity, alignment: .leading)
				.card()
			}
		}

		private var accessLog: some View {
			VStack(alignment: .leading, spacing: Spacing.s2) {
				if let last = bridge.lastRead {
					Text("Last read by an AI app \(last.formatted(.relative(presentation: .named)))")
						.accessibilityIdentifier("settings.bridge.lastRead")
				} else {
					Text("No AI app has read this budget yet.")
						.accessibilityIdentifier("settings.bridge.lastRead")
				}
				if !bridge.access.isEmpty {
					Grid(alignment: .leading, horizontalSpacing: Spacing.s4, verticalSpacing: Spacing.s1) {
						ForEach(Array(bridge.access.prefix(5).enumerated()), id: \.offset) { _, entry in
							GridRow {
								Text((try? Date(entry.at, strategy: .iso8601))?.formatted(date: .abbreviated, time: .shortened) ?? entry.at)
								Text(entry.tool)
								Text("\(entry.rows) rows")
							}
							.font(.text(.caption))
							.foregroundStyle(.textSecondary)
						}
					}
				}
			}
			.font(.text(.body))
		}
	}
}
