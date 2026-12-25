import SwiftUI
import VeritasDesign
import VeritasKit

extension View {
	/// The confirmation every Delete Budget starts. The Open Budget sheet asks
	/// from its own window, so the window under it holds back while it shows.
	func confirmsBudgetDeletion(_ model: WorkspaceModel, isActive: Bool = true) -> some View {
		takeoverConfirm(
			item: Binding(
				get: { isActive ? model.pendingDeletion : nil },
				set: { if $0 == nil, isActive { model.pendingDeletion = nil } }
			),
			title: { "Delete \($0.title)?" },
			message: { deletion in
				deletion.isOpen
					? "We'll close it and move \(deletion.document.lastPathComponent) to the Trash."
					: "\(deletion.document.lastPathComponent) moves to the Trash."
			}
		) { deletion in
			ConfirmButton("Move to Trash", role: .destructive) {
				Task { await model.confirmDeletion(deletion) }
			}
			.keyboardShortcut(.defaultAction)
			.accessibilityIdentifier("deleteBudget.confirm")
		}
	}
}

/// "Delete Budget" in a menu: the open budget and every recent one, each asking first.
struct DeleteBudgetMenu: View {
	let model: WorkspaceModel

	var body: some View {
		Menu("Delete Budget") {
			if let overview = model.overview {
				deleteButton(name: overview.name, document: overview.document)
			}
			ForEach(model.recents.entries(besides: model.overview?.document)) { budget in
				deleteButton(name: budget.name, document: budget.document)
			}
		}
		.disabled(model.phase == .working || model.isOnboardingActive || (model.overview == nil && model.recents.entries.isEmpty))
		.accessibilityIdentifier("deleteBudgetMenu")
	}

	private func deleteButton(name: String?, document: URL) -> some View {
		Button("\(name ?? RecentBudgetItems.untitled)…") {
			model.askToDelete(name: name, document: document)
		}
		.accessibilityIdentifier("deleteBudget.\(name ?? RecentBudgetItems.untitled)")
	}
}
