import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// The Budget screen's part of the Budget menu (design/layouts.md §7), published
/// for its window. An action that can't run now is `nil`, and its item is dimmed.
struct BudgetMenuActions {
	var moveBudget: (() -> Void)?
	var addEnvelope: (() -> Void)?
	var addGroup: (() -> Void)?
	var closeEnvelope: (() -> Void)?
	var collapseAll: (() -> Void)?
	var expandAll: (() -> Void)?
}

extension FocusedValues {
	@Entry var budgetMenu: BudgetMenuActions?
}

/// Budget › Add Group…, and Add Envelope… with no envelope selected: the name,
/// and for an envelope the group it goes in, which starts at the first spending group.
struct NewFromMenuSheet: View {
	enum Kind: Identifiable {
		case group
		case envelope

		var id: Self { self }
	}

	let kind: Kind
	let screen: BudgetScreenModel
	@State private var name = ""
	@State private var groupID: String
	@FocusState private var isNameFocused: Bool
	@Environment(\.dismissTakeover) private var dismiss

	init(kind: Kind, screen: BudgetScreenModel) {
		self.kind = kind
		self.screen = screen
		_groupID = State(initialValue: screen.groupForNewEnvelope ?? "")
	}

	private var trimmed: String { name.trimmingCharacters(in: .whitespaces) }

	var body: some View {
		TakeoverDialog(kind == .group ? "New group" : "New envelope") {
			VStack(alignment: .leading, spacing: Spacing.s4) {
				TextField("Name", text: $name)
					.veritasField()
					.focused($isNameFocused)
					.onSubmit(add)
					.accessibilityIdentifier("newFromMenu.name")
				if kind == .envelope {
					Picker("Group", selection: $groupID) {
						ForEach(screen.groupsForNewEnvelopes, id: \.id) { group in
							Text(group.name).tag(group.id)
						}
					}
					.accessibilityIdentifier("newFromMenu.group")
				}
			}
		} footer: {
			Button("Cancel") { dismiss() }
				.buttonStyle(.secondary)
			Button(kind == .group ? "Add Group" : "Add Envelope", action: add)
				.buttonStyle(.primary)
				.keyboardShortcut(.defaultAction)
				.disabled(trimmed.isEmpty || (kind == .envelope && groupID.isEmpty))
				.accessibilityIdentifier("newFromMenu.add")
		}
		.tracksUnsavedEdits([name])
		.focusOnAppear($isNameFocused)
		.containerIdentifier("sheet.newFromMenu")
	}

	private func add() {
		guard !trimmed.isEmpty else { return }
		Task {
			let added = switch kind {
			case .group: await screen.createGroup(named: trimmed)
			case .envelope: await screen.createEnvelope(in: groupID, named: trimmed)
			}
			if added { dismiss() }
		}
	}
}
