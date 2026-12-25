import SwiftUI
import VeritasDesign
import VeritasKit

/// Everything AI in one section: Ask Mo Nee, Connect an AI app, and the
/// Suggestions AI apps send back. The toolbar's segmented control switches them.
struct MagicMoneyScreen: View {
	let workspace: WorkspaceModel
	let conversation: AskConversation

	var body: some View {
		Group {
			switch workspace.magicMoneyTab {
			case .ask:
				AskView(workspace: workspace, conversation: conversation, layout: .page)
					.containerIdentifier("magicMoney.ask")
			case .connect:
				ConnectPage(workspace: workspace)
			case .suggestions:
				SuggestionsPage(workspace: workspace)
			}
		}
		.background(.surfaceWindow)
		.outerContainerIdentifier("screen.magicMoney")
	}
}

/// Ask, Connect and Suggestions, in Magic Money's toolbar.
struct MagicMoneyTabs: View {
	@Bindable var model: WorkspaceModel

	var body: some View {
		ToolbarSegments("Magic Money", selection: $model.magicMoneyTab, options: MagicMoneyTab.allCases.map { ($0, $0.title) })
			.accessibilityIdentifier("magicMoney.tabs")
	}
}
