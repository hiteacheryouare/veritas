import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Connecting an AI app: the switch, then the steps that set the app up, when
/// it last read this budget and what it can see.
struct ConnectionCard: View {
	let workspace: WorkspaceModel
	let names: BudgetNames

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			VStack(alignment: .leading, spacing: Spacing.s1) {
				Text(MagicMoneyWords.connectTitle)
					.font(.text(.title, weight: .semibold))
					.accessibilityAddTraits(.isHeader)
				Text(MagicMoneyWords.connectLine)
					.font(.text(.body))
					.foregroundStyle(.textSecondary)
					.fixedSize(horizontal: false, vertical: true)
				Explainer(MagicMoneyWords.connectExplainer)
			}
			.reportsFrame("connect.heading")
			if let bridge = workspace.bridge {
				AIAppAccessToggle(workspace: workspace, bridge: bridge, isInCard: true)
				if bridge.isOn {
					Divider().overlay(Color.separator)
					ConnectionSetup(bridge: bridge, names: names)
						.motionTransition(.fade)
				}
			}
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.card()
		.motion(.settle, value: workspace.bridge?.isOn)
		.containerIdentifier("magicMoney.connect")
	}
}

private struct ConnectionSetup: View {
	@Bindable var bridge: BridgeModel
	let names: BudgetNames
	@State private var didCopy = false
	@State private var didCopyPrompt = false
	@State private var showsByHand = false

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s4) {
			steps
			byHand
			lastRead
			SnapshotChoicesOptions(title: MagicMoneyWords.Setup.whatItSees, choices: $bridge.choices, names: names, identifierPrefix: "settings.bridge", access: bridge.access)
		}
		.font(.text(.body))
		.task(id: bridge.isOn) {
			while bridge.isOn, !Task.isCancelled {
				bridge.refreshAccess()
				try? await Task.sleep(for: .seconds(3))
			}
		}
	}

	private var steps: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			step(1, MagicMoneyWords.Setup.copyStep) {
				if let prompt = bridge.setupPrompt {
					Button(didCopyPrompt ? MagicMoneyWords.copiedSetupPrompt : MagicMoneyWords.copySetupPrompt) {
						SystemPasteboard().copy(prompt)
						didCopyPrompt = true
						AccessibilityNotification.Announcement(MagicMoneyWords.copiedSetupPrompt).post()
					}
					.buttonStyle(.primary)
					.accessibilityIdentifier("settings.bridge.copyPrompt")
				}
			}
			step(2, MagicMoneyWords.Setup.pasteStep) {}
			step(3, MagicMoneyWords.Setup.askStep) {}
		}
	}

	private func step(_ number: Int, _ text: String, @ViewBuilder action: () -> some View) -> some View {
		HStack(alignment: .firstTextBaseline, spacing: Spacing.s3) {
			Text(number, format: .number)
				.font(.figures(.body, weight: .semibold))
				.foregroundStyle(.textSecondary)
				.frame(width: Spacing.s4, alignment: .leading)
			Text(text)
				.fixedSize(horizontal: false, vertical: true)
			Spacer(minLength: Spacing.s2)
			action()
		}
		.accessibilityElement(children: .contain)
	}

	@ViewBuilder private var byHand: some View {
		if let snippet = bridge.configSnippet {
			MoreOptions(MagicMoneyWords.Setup.byHand, identifier: "settings.bridge.byHand", isExpanded: $showsByHand) {
				VStack(alignment: .leading, spacing: Spacing.s2) {
					Text(MagicMoneyWords.Setup.byHandLine)
						.fixedSize(horizontal: false, vertical: true)
					Text(snippet)
						.font(.mono(.caption))
						.textSelection(.enabled)
						.frame(maxWidth: .infinity, alignment: .leading)
						.padding(Spacing.s3)
						.background(.surfaceField, in: .rect(cornerRadius: Radius.field))
						.accessibilityIdentifier("settings.bridge.snippet")
					Button(didCopy ? MagicMoneyWords.Setup.copiedByHand : MagicMoneyWords.Setup.copyByHand) {
						SystemPasteboard().copy(snippet)
						didCopy = true
						AccessibilityNotification.Announcement(MagicMoneyWords.Setup.copiedByHand).post()
					}
					.buttonStyle(.secondary)
					.accessibilityIdentifier("settings.bridge.copy")
				}
			}
		}
	}

	private var lastRead: some View {
		HStack(spacing: Spacing.s2) {
			Text(bridge.lastRead.map { MagicMoneyWords.Setup.lastRead($0.formatted(.relative(presentation: .named))) } ?? MagicMoneyWords.Setup.neverRead)
				.accessibilityIdentifier("settings.bridge.lastRead")
			WhenBusy(bridge.isOn && bridge.lastRead == nil) { WorkingMark("Waiting for the AI app") }
		}
	}
}

enum AIAppAccessLog {
	/// The access log's tools (crates/veritas-mcp/src/tools.rs), in words.
	static func words(_ tool: String) -> String {
		switch tool {
		case "budget_month": "Read the budget"
		case "accounts": "Read accounts"
		case "goals": "Read goals"
		case "bills": "Read bills, paychecks and scheduled transactions"
		case "net_profit": "Read Net profit"
		case "transactions": "Read transactions"
		case "snapshot": "Read the snapshot"
		case "proposal_format", "proposal_prompt": "Read how to send suggestions"
		case "propose": "Sent suggestions"
		case "proposal_status": "Checked on suggestions"
		default: tool
		}
	}
}
