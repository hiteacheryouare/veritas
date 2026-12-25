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
		if case .screen(let screen) = model.destination, !screen.siblings.isEmpty {
			ToolbarItem(placement: .principal) {
				SiblingSwitcher(model: model, current: screen)
			}
		}
		if model.destination == .screen(.magicMoney) {
			ToolbarItem(placement: .principal) {
				MagicMoneyTabs(model: model)
			}
		}
		ToolbarItem(placement: .primaryAction) {
			GoToAnythingButton { model.isPaletteShown = true }
		}
		ToolbarSpacer(.fixed, placement: .primaryAction)
		ToolbarItem(placement: .primaryAction) {
			Toggle(isOn: $model.isAssistantShown) {
				Label(MagicMoneyWords.askMenu, systemImage: MagicMoneyWords.symbol)
					.labelStyle(WaitingCountLabelStyle(count: model.pendingProposalChanges))
			}
			.toggleStyle(.button).veritasToggle()
			.disabled(!model.offersAssistantPanel)
			.help(MagicMoneyWords.askHelp)
			.accessibilityLabel(MagicMoneyWords.askMenu)
			.accessibilityValue(model.pendingProposalChanges > 0 ? MagicMoneyWords.toReview(model.pendingProposalChanges) : "")
			.accessibilityIdentifier("toolbar.assistant")
		}
		.visibilityPriority(.high)
		// The wand is the whole budget's, so a page's own actions never share its glass.
		ToolbarSpacer(.fixed, placement: .primaryAction)
	}
}

/// The wand, and beside it how many suggestions wait, when any do.
private struct WaitingCountLabelStyle: LabelStyle {
	let count: Int

	func makeBody(configuration: Configuration) -> some View {
		HStack(spacing: Spacing.s1) {
			configuration.icon
			if count > 0 {
				Text(count, format: .number)
					.font(.figures(.body))
					.monospacedDigit()
			}
		}
	}
}

/// Moves between pages the sidebar lists under one item, such as Bills and Rules.
/// Two pages are segments. Insights' five are a pop-up: as segments they take
/// 450 points, and with Ask showing they push a page's own actions into the »
/// menu at 1280 points wide.
struct SiblingSwitcher: View {
	let model: WorkspaceModel
	let current: Screen

	var body: some View {
		let page = Binding(
			get: { current },
			set: { model.go(to: .screen($0)) }
		)
		Group {
			if current.siblings.count > 2 {
				Picker("Page", selection: page) {
					ForEach(current.siblings, id: \.self) { Text($0.title).tag($0) }
				}
				.pickerStyle(.menu)
				.fixedSize()
			} else {
				ToolbarSegments("Page", selection: page, options: current.siblings.map { ($0, $0.title) })
			}
		}
		.accessibilityIdentifier("toolbar.pages")
	}
}
