import SwiftUI
import VeritasDesign
import VeritasKit

/// One conversation per open budget, shared by the inspector and Magic
/// Money's Ask page, so a question asked in one is there in the other.
@MainActor
final class AskConversation {
	private var panel: AssistantPanelModel?
	private var document: URL?

	func panel(for workspace: WorkspaceModel, settings: AssistantSettings) -> AssistantPanelModel {
		if let panel, document == workspace.overview?.document { return panel }
		let made = AssistantPanelModel(makeAnswerer: settings.makeAnswerer) { [weak workspace] in
			guard let workspace, let queries = workspace.readOnlyQueries else { return nil }
			return AssistantContext(queries: queries, format: workspace.format, today: WorkspaceModel.today())
		}
		panel = made
		document = workspace.overview?.document
		return made
	}
}

/// Ask Mo Nee, beside a page or as Magic Money's Ask page. When Mo Nee is off
/// or can't run here, it says why and offers Connect instead.
struct AskView: View {
	let workspace: WorkspaceModel
	let conversation: AskConversation
	var layout = AssistantPanel.Layout.inspector
	@Environment(AssistantSettings.self) private var settings: AssistantSettings?

	var body: some View {
		if let settings, settings.offersPanel {
			AssistantPanel(
				model: conversation.panel(for: workspace, settings: settings),
				layout: layout,
				waiting: layout == .inspector ? workspace.pendingProposalChanges : 0,
				openMagicMoney: layout == .inspector ? { workspace.openMagicMoney(.ask) } : nil,
				review: { workspace.openMagicMoney(.suggestions) }
			)
		} else {
			unavailable
		}
	}

	private var unavailableTitle: String {
		if case .unavailable = settings?.availability { return MagicMoneyWords.askUnavailableTitle }
		return settings == nil ? MagicMoneyWords.askUnavailableTitle : MagicMoneyWords.askOffTitle
	}

	private var unavailable: some View {
		VStack(spacing: 0) {
			if layout == .inspector {
				HStack {
					AssistantTitle()
					Spacer()
					Button(MagicMoneyWords.open) { workspace.openMagicMoney(.ask) }
						.buttonStyle(.ghost)
						.controlSize(.small)
						.accessibilityIdentifier("assistant.openMagicMoney")
				}
				.padding(.horizontal, Spacing.s3)
				.frame(height: Size.control)
				.background(.bar)
				Divider()
			}
			Spacer(minLength: 0)
			EmptyState(unavailableTitle, symbol: MagicMoneyWords.symbol, message: settings?.availability?.explanation ?? MagicMoneyWords.askOffLine) {
				VStack(spacing: Spacing.s2) {
					if let settings, settings.canTurnOn, !settings.isOn {
						Button(MagicMoneyWords.turnOnAsk) { settings.isOn = true }
							.buttonStyle(.primary)
							.accessibilityIdentifier("assistant.turnOn")
					}
					Button(MagicMoneyWords.connectInstead) { workspace.openMagicMoney(.connect) }
						.buttonStyle(.secondary)
						.accessibilityIdentifier("assistant.connectInstead")
				}
			}
			Spacer(minLength: 0)
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.background(.surfaceWindow)
		.containerIdentifier("assistant.unavailable")
	}
}
