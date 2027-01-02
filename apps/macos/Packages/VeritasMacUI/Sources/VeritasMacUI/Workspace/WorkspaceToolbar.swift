import SwiftUI
import VeritasDesign
import VeritasKit

struct WorkspaceToolbar: ToolbarContent {
	@Bindable var model: WorkspaceModel

	var body: some ToolbarContent {
		if model.destination == .screen(.budget) {
			ToolbarItem(placement: .primaryAction) {
				MoreMenu(identifier: "toolbar.more") {
					Toggle("Dense Rows", isOn: Binding(get: { model.isDense }, set: { _ in model.toggleDense() }))
						.accessibilityIdentifier("toolbar.dense")
					Toggle("Show Hidden Envelopes", isOn: $model.showsHiddenEnvelopes)
						.accessibilityIdentifier("toolbar.showHidden")
				}
			}
			ToolbarSpacer(.fixed, placement: .primaryAction)
		}
		if case .screen(let screen) = model.destination, !screen.siblings.isEmpty, model.pageBack == nil {
			ToolbarItem(placement: .principal) {
				SiblingSwitcher(model: model, current: screen)
			}
			.visibilityPriority(.high)
		}
		ToolbarItem(placement: .primaryAction) {
			GoToAnythingButton { model.isPaletteShown = true }
		}
		ToolbarSpacer(.fixed, placement: .primaryAction)
	}
}

/// Moves between pages the sidebar lists under one item: Scheduled and Rules, Forecast and What-ifs, Reports' four tabs.
struct SiblingSwitcher: View {
	let model: WorkspaceModel
	let current: Screen

	var body: some View {
		let page = Binding(
			get: { current },
			set: { model.go(to: .screen($0)) }
		)
		if current.siblings.contains(.wrapped) {
			SeasonalReader(model: model) { switcher(page, ribboned: $0.wrappedYear == nil ? nil : .wrapped) }
		} else {
			switcher(page)
		}
	}

	private func switcher(_ page: Binding<Screen>, ribboned: Screen? = nil) -> some View {
		ToolbarSegments("Page", selection: page, options: current.siblings.map { ($0, $0.siblingTitle) }, ribboned: ribboned)
			.accessibilityIdentifier("toolbar.pages")
	}
}
