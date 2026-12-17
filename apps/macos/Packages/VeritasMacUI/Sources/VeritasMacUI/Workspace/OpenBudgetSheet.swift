import SwiftUI
import VeritasDesign
import VeritasKit

/// Budget files opened on this Mac, most recently opened first, and Open
/// Other… for any other `.veritas` file.
struct OpenBudgetSheet: View {
	let recents: RecentBudgets
	let open: (RecentBudgets.Entry) -> Void
	let openOther: () -> Void
	let delete: (RecentBudgets.Entry) -> Void
	@Environment(\.dismiss) private var dismiss
	@State private var selection: RecentBudgets.Entry.ID?

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s4) {
			Text("Open budget")
				.font(.text(.title, weight: .semibold))
			if recents.entries.isEmpty {
				EmptyState("No recent budgets", symbol: "folder", message: "Budgets you open show here. Open Other… finds a budget file.")
			} else {
				List(recents.entries, selection: $selection) { budget in
					HStack {
						Text(budget.name ?? RecentBudgetItems.untitled)
						Spacer()
						Text(recents.isAvailable(budget) ? budget.place : "Missing")
							.foregroundStyle(.textSecondary)
					}
					.opacity(recents.isAvailable(budget) ? 1 : 0.5)
					.accessibilityElement(children: .combine)
					.accessibilityIdentifier("openBudget.\(budget.name ?? RecentBudgetItems.untitled)")
				}
				.scrollContentBackground(.hidden)
				.cardSurface()
				.frame(height: 220)
				.contextMenu(forSelectionType: RecentBudgets.Entry.ID.self) { ids in
					if let budget = chosen(ids.first) {
						Button("Delete…", role: .destructive) { delete(budget) }
					}
				} primaryAction: { ids in
					openable(ids.first).map(open)
				}
			}
			HStack {
				Button("Open Other…", action: openOther)
					.buttonStyle(.secondary)
					.accessibilityIdentifier("openBudget.openOther")
				MoreMenu(identifier: "openBudget.more") {
					Button("Delete…", role: .destructive) { openable(selection).map(delete) }
						.disabled(openable(selection) == nil)
						.accessibilityIdentifier("openBudget.delete")
				}
				.menuStyle(.button)
				.buttonStyle(.icon)
				Spacer()
				Button("Cancel", role: .cancel) { dismiss() }
					.buttonStyle(.secondary)
					.keyboardShortcut(.cancelAction)
				Button("Open") { openable(selection).map(open) }
					.buttonStyle(.primary)
					.keyboardShortcut(.defaultAction)
					.disabled(openable(selection) == nil)
					.accessibilityIdentifier("openBudget.open")
			}
		}
		.padding(Spacing.s5)
		.frame(width: 480)
		.onAppear { selection = recents.entries.first(where: recents.isAvailable)?.id }
		.containerIdentifier("sheet.openBudget")
	}

	private func chosen(_ id: RecentBudgets.Entry.ID?) -> RecentBudgets.Entry? {
		recents.entries.first { $0.id == id }
	}

	/// A file that's missing can't be opened or deleted from here.
	private func openable(_ id: RecentBudgets.Entry.ID?) -> RecentBudgets.Entry? {
		chosen(id).flatMap { recents.isAvailable($0) ? $0 : nil }
	}
}
