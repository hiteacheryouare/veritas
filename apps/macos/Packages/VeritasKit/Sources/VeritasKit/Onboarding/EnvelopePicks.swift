import Foundation
import Observation
import VeritasCore

/// The starter envelopes a new budget offers, and which of them the user keeps.
/// The core creates the whole starter set (docs/finance/starter-categories.md);
/// the picks only decide which of them stay on the Budget screen. The rest are
/// hidden, not deleted.
@MainActor
@Observable
public final class EnvelopePicks {
	public struct Envelope: Identifiable, Hashable, Sendable {
		public let id: String
		public let name: String
		public var isPicked: Bool
		let wasHidden: Bool
	}

	public struct Group: Identifiable, Hashable, Sendable {
		public let id: String
		public let name: String
		public var envelopes: [Envelope]
		let wasHidden: Bool
	}

	/// The envelopes most people start with.
	public static let usual: Set<String> = [
		"Rent", "Electricity and Gas", "Water and Trash", "Internet and Phone",
		"Groceries", "Dining Out", "Fuel and Transit", "Health Insurance",
		"Car Insurance", "Medical", "Entertainment", "Gifts", "Miscellaneous", "Savings"
	]

	/// Groups the picks leave alone: they exist for gross paychecks, not for planning a month.
	static let leftAlone: Set<String> = ["Paycheck Deductions"]

	public private(set) var groups: [Group] = []

	public init() {}

	public var pickedCount: Int {
		groups.reduce(0) { $0 + $1.envelopes.filter(\.isPicked).count }
	}

	/// Reads the budget's own groups, so a name is never typed out twice. An
	/// envelope the user already unhid or hid keeps that choice.
	public func load(from sheet: BudgetMonth, keepingChoices: Bool = false, alsoPicking extra: Set<String> = []) {
		let previous = Dictionary(uniqueKeysWithValues: groups.flatMap(\.envelopes).map { ($0.id, $0.isPicked) })
		groups = sheet.groups
			.filter { !$0.isIncome && !Self.leftAlone.contains($0.name) }
			.map { group in
				Group(
					id: group.id,
					name: group.name,
					envelopes: group.envelopes.map { envelope in
						Envelope(
							id: envelope.id,
							name: envelope.name,
							isPicked: keepingChoices ? previous[envelope.id] ?? Self.isPickedByDefault(envelope, extra: extra) : Self.isPickedByDefault(envelope, extra: extra),
							wasHidden: envelope.hidden
						)
					},
					wasHidden: group.hidden
				)
			}
	}

	private static func isPickedByDefault(_ envelope: EnvelopeRow, extra: Set<String>) -> Bool {
		usual.contains(envelope.name) || extra.contains(envelope.name)
	}

	public func toggle(_ id: Envelope.ID) {
		for groupIndex in groups.indices {
			guard let index = groups[groupIndex].envelopes.firstIndex(where: { $0.id == id }) else { continue }
			groups[groupIndex].envelopes[index].isPicked.toggle()
		}
	}

	/// What setting the picks changes: the envelopes and groups whose hidden
	/// state differs from what the budget has now.
	public var commands: [Command] {
		var commands: [Command] = []
		for group in groups {
			let keepsAny = group.envelopes.contains(where: \.isPicked)
			if group.wasHidden == keepsAny {
				commands.append(.setCategoryGroupHidden(groupId: group.id, hidden: !keepsAny))
			}
			for envelope in group.envelopes where envelope.wasHidden == envelope.isPicked {
				commands.append(.setCategoryHidden(categoryId: envelope.id, hidden: !envelope.isPicked))
			}
		}
		return commands
	}
}
