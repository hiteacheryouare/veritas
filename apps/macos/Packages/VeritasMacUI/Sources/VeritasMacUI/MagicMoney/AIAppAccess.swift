import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// The switch that lets AI apps on this Mac read this budget, off until the
/// person turns it on. Settings › Magic Money shows it as a grouped row;
/// Connect already has it in a card, so there it is a plain row.
struct AIAppAccessToggle: View {
	static let title = "Let AI apps on this Mac read this budget"

	@Bindable var bridge: BridgeModel
	var isInCard = false
	@State private var isConfirmingOff = false

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			if isInCard {
				HStack {
					Text(Self.title)
					Spacer(minLength: Spacing.s4)
					toggle
				}
				.font(.text(.body))
				.frame(minHeight: Size.row)
				.reportsFrame("bridge.row")
			} else {
				GroupedRows {
					LabeledRow(Self.title) { toggle }
						.settingsTarget("assistant.bridge")
				}
			}
			if let reason = bridge.unavailableReason {
				Text(reason)
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
					.accessibilityIdentifier("settings.bridge.unavailable")
			}
			if let problem = bridge.problem {
				ProblemNote(text: problem)
					.accessibilityIdentifier("settings.bridge.problem")
			}
		}
		.takeoverConfirm("Turn off access for AI apps?", isPresented: $isConfirmingOff, message: "AI apps set up with this budget will stop finding it.") {
			ConfirmButton("Turn Off") { Task { await bridge.turnOff() } }
				.accessibilityIdentifier("settings.bridge.confirmOff")
		}
	}

	private var toggle: some View {
		Toggle(Self.title, isOn: Binding(
			get: { bridge.isOn },
			set: { isOn in
				if isOn { Task { await bridge.turnOn() } } else { isConfirmingOff = true }
			}
		))
		.toggleStyle(.switch).veritasToggle()
		.labelsHidden()
		.disabled(!bridge.canTurnOn)
		.accessibilityIdentifier("settings.bridge")
	}
}

/// What an AI app needs once access is on: the MCP setup to paste into it,
/// what it may read, and when it last read.
struct AIAppAccessDetails: View {
	let workspace: WorkspaceModel
	@Bindable var bridge: BridgeModel
	@State private var names = BudgetNames.empty
	@State private var didCopy = false
	@State private var didCopyPrompt = false

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			setup
			SnapshotChoicesForm(choices: $bridge.choices, names: names, identifierPrefix: "settings.bridge")
			accessLog
		}
		.task { names = await workspace.budgetNames() }
		.task(id: bridge.isOn) {
			while bridge.isOn, !Task.isCancelled {
				bridge.refreshAccess()
				try? await Task.sleep(for: .seconds(3))
			}
		}
	}

	@ViewBuilder private var setup: some View {
		if let snippet = bridge.configSnippet {
			VStack(alignment: .leading, spacing: Spacing.s2) {
				Text("Paste this into your AI app's MCP settings so it can find this budget.")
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
				if let prompt = bridge.setupPrompt {
					Text(MagicMoneyWords.setupPromptLine)
						.font(.text(.body))
						.fixedSize(horizontal: false, vertical: true)
					HStack {
						Button(didCopyPrompt ? MagicMoneyWords.copiedSetupPrompt : MagicMoneyWords.copySetupPrompt) {
							SystemPasteboard().copy(prompt)
							didCopyPrompt = true
							AccessibilityNotification.Announcement(MagicMoneyWords.copiedSetupPrompt).post()
						}
						.buttonStyle(.secondary)
						.accessibilityIdentifier("settings.bridge.copyPrompt")
						Spacer()
					}
				}
				Text("An AI app you connect can send what it reads to its company's servers.")
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
			}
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
							Text(Self.toolWords(entry.tool))
							Text(entry.rows == 1 ? "1 row" : "\(entry.rows) rows")
						}
						.font(.text(.caption))
						.foregroundStyle(.textSecondary)
					}
				}
			}
		}
		.font(.text(.body))
	}

	/// The access log's tools (crates/veritas-mcp/src/tools.rs), in words.
	static func toolWords(_ tool: String) -> String {
		switch tool {
		case "budget_month": "Read the budget"
		case "accounts": "Read accounts"
		case "goals": "Read goals"
		case "bills": "Read bills"
		case "net_profit": "Read Net Profit"
		case "transactions": "Read transactions"
		case "snapshot": "Read the snapshot"
		case "proposal_format", "proposal_prompt": "Read how to send Suggestions"
		case "propose": "Sent Suggestions"
		case "proposal_status": "Checked on Suggestions"
		default: tool
		}
	}
}

/// Settings › Magic Money › AI apps: the switch, and the way to Connect, where the setup lives.
struct OtherAIAppsSettingsView: View {
	let model: WorkspaceModel

	var body: some View {
		if let bridge = model.bridge {
			VStack(alignment: .leading, spacing: Spacing.s3) {
				AIAppAccessToggle(bridge: bridge)
				Button(MagicMoneyWords.settingsLink) {
					model.openMagicMoney(.connect)
				}
				.buttonStyle(.ghost)
				.accessibilityIdentifier("settings.bridge.setUp")
			}
			.padding(Spacing.s5)
			.frame(maxWidth: 640, alignment: .leading)
			.frame(maxWidth: .infinity, alignment: .leading)
		}
	}
}
