import SwiftUI
import VeritasDesign
import VeritasKit

struct WorkspaceToolbar: ToolbarContent {
	@Bindable var model: WorkspaceModel
	var offersAssistant = false

	var body: some ToolbarContent {
		if model.destination == .screen(.budget) {
			ToolbarItem(placement: .primaryAction) {
				MoreMenu(identifier: "toolbar.more") {
					Toggle("Dense rows", isOn: Binding(get: { model.isDense }, set: { _ in model.toggleDense() }))
						.accessibilityIdentifier("toolbar.dense")
					Toggle("Show hidden envelopes", isOn: $model.showsHiddenEnvelopes)
						.accessibilityIdentifier("toolbar.showHidden")
				}
			}
		}
		if case .screen(let screen) = model.destination, !screen.siblings.isEmpty {
			ToolbarItem(placement: .principal) {
				SiblingSwitcher(model: model, current: screen)
			}
		}
		ToolbarItem(placement: .primaryAction) {
			GoToAnythingButton { model.isPaletteShown = true }
		}
		if offersAssistant {
			ToolbarItem(placement: .primaryAction) {
				Toggle(isOn: $model.isAssistantShown) {
					Label("Ask", systemImage: "text.bubble")
				}
				.toggleStyle(.button)
				.help("Ask about this budget")
				.accessibilityIdentifier("toolbar.assistant")
			}
		}
	}
}

/// Moves between pages the sidebar lists under one item, such as Bills and Rules.
/// Two pages are segments. Insights' five are a pop-up: as segments they take
/// 450 points, and with Ask showing they push a page's own actions into the »
/// menu at 1280 points wide.
private struct SiblingSwitcher: View {
	let model: WorkspaceModel
	let current: Screen

	var body: some View {
		let picker = Picker("Page", selection: Binding(
			get: { current },
			set: { model.go(to: .screen($0)) }
		)) {
			ForEach(current.siblings, id: \.self) { Text($0.title).tag($0) }
		}
		Group {
			if current.siblings.count > 2 {
				picker.pickerStyle(.menu).fixedSize()
			} else {
				picker.segmentedChoice()
			}
		}
		.accessibilityIdentifier("toolbar.pages")
	}
}
