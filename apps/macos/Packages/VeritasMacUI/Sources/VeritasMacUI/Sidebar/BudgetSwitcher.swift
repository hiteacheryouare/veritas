import SwiftUI
import VeritasDesign
import VeritasKit

/// The open budget's name at the top of the sidebar, as a menu of the budgets
/// opened recently and the ways to open another.
struct BudgetSwitcher: View {
	let model: WorkspaceModel

	var body: some View {
		Menu {
			RecentBudgetItems(model: model)
			Divider()
			Button("Open…") { model.showOpenPicker() }
			Button("New Budget…") { model.startNewBudget() }
			Menu("Import") {
				Button("From Actual…") { model.isImportPanelShown = true }
				Button("From YNAB…") { model.isYnabPickerShown = true }
					.disabled(!model.canImportYnab)
				Button("Bank File…") { model.isTransactionFilePickerShown = true }
					.disabled(model.importTargetAccount == nil)
				Button("CSV From Another App…") { model.isAppCsvPickerShown = true }
					.disabled(!model.canImportAppCsv)
			}
			Divider()
			DeleteBudgetMenu(model: model)
		} label: {
			HStack(spacing: Spacing.s1) {
				Text(name)
					.font(.text(.body, weight: .semibold))
					.foregroundStyle(.textPrimary)
					.lineLimit(1)
				Image(systemName: "chevron.up.chevron.down")
					.imageScale(.small)
					.foregroundStyle(.textSecondary)
					.accessibilityHidden(true)
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			.contentShape(.rect)
			.accessibilityElement(children: .ignore)
		}
		.menuStyle(.button)
		.buttonStyle(.plain)
		.menuIndicator(.hidden)
		.disabled(model.phase == .working)
		.help("Switch budget")
		.accessibilityLabel(name)
		.accessibilityIdentifier("budgetSwitcher")
	}

	private var name: String {
		model.overview?.name ?? RecentBudgetItems.untitled
	}
}

/// The recent budgets other than the open one, most recent first. The sidebar
/// menu and File › Open Recent share them.
struct RecentBudgetItems: View {
	static let untitled = "Untitled budget"

	let model: WorkspaceModel

	var body: some View {
		ForEach(model.recents.entries(besides: model.overview?.document)) { budget in
			let isAvailable = model.recents.isAvailable(budget)
			Button {
				Task { await model.switchTo(budget) }
			} label: {
				Text(budget.name ?? Self.untitled)
				Text(isAvailable ? budget.place : "Not available: \(budget.place)")
			}
			.disabled(!isAvailable || model.phase == .working)
			.accessibilityIdentifier("recentBudget.\(budget.name ?? Self.untitled)")
		}
	}
}

/// The Veritas lockup above the budget's name. It's decoration, so VoiceOver
/// skips it. At launch the launch logo lands on it, so it stays hidden until then.
struct SidebarLockup: View {
	/// Above design/brand's 11 pt minimum, with half of it as clear space above and below.
	static let capHeight: CGFloat = 13

	@Environment(\.launchCovers) private var isCovered
	@Environment(\.sidebarLockupMoved) private var moved

	var body: some View {
		VeritasLockup(capHeight: Self.capHeight)
			.foregroundStyle(Color.accent)
			.padding(.vertical, Self.capHeight / 2)
			.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { moved?($0) }
			.opacity(isCovered ? 0 : 1)
			.accessibilityHidden(true)
	}
}

extension EnvironmentValues {
	/// The launch logo still covers the window.
	@Entry var launchCovers = false
	/// Where the sidebar's lockup draws, for the launch logo to land on.
	@Entry var sidebarLockupMoved: ((CGRect) -> Void)? = nil
}
