import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// The redaction choices behind one button, which says how many of them hide something.
struct SnapshotChoicesOptions: View {
	let title: String
	@Binding var choices: SnapshotChoices
	let names: BudgetNames
	let identifierPrefix: String
	/// What AI apps read lately, newest first.
	var access: [BridgeAccessEntry] = []
	@State private var isExpanded = false

	var body: some View {
		MoreOptions(MagicMoneyWords.choices(title, hidden: choices.hiddenCount), identifier: "\(identifierPrefix).options", isExpanded: $isExpanded) {
			VStack(alignment: .leading, spacing: Spacing.s4) {
				SnapshotChoicesForm(choices: $choices, names: names, identifierPrefix: identifierPrefix)
				if !access.isEmpty { log }
			}
		}
	}

	private var log: some View {
		Grid(alignment: .leading, horizontalSpacing: Spacing.s4, verticalSpacing: Spacing.s1) {
			ForEach(Array(access.prefix(5).enumerated()), id: \.offset) { _, entry in
				GridRow {
					Text((try? Date(entry.at, strategy: .iso8601))?.formatted(date: .abbreviated, time: .shortened) ?? entry.at)
					Text(AIAppAccessLog.words(entry.tool))
					Text(entry.rows == 1 ? "1 item" : "\(entry.rows) items")
				}
			}
		}
		.font(.text(.caption))
		.foregroundStyle(.textSecondary)
	}
}

/// What an AI app or a snapshot leaves out, wherever that is chosen.
struct SnapshotChoicesForm: View {
	static let hidePayees = "Hide payee names"
	static let amounts = "Amounts"
	static let leftOutNote = "Accounts and envelopes you leave out still count in your totals, so their amounts can sometimes be worked out."
	static let percentNote = "Percentages hide the amounts but not how your money is divided, so one real amount is enough for an AI app to work out the rest."
	static let freeTextNote = "Names and notes go in as you wrote them, including any amounts in them. Hide notes leaves the notes out."
	static let namesNote = "Names go in as you wrote them, including any amounts in them."

	@Binding var choices: SnapshotChoices
	let names: BudgetNames
	let identifierPrefix: String

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			Toggle(Self.hidePayees, isOn: $choices.hidePayees)
				.accessibilityIdentifier("\(identifierPrefix).hidePayees")
			Toggle("Hide notes", isOn: $choices.hideNotes)
				.accessibilityIdentifier("\(identifierPrefix).hideNotes")
			HStack {
				Toggle("Include transactions", isOn: $choices.includesTransactions)
					.accessibilityIdentifier("\(identifierPrefix).transactions")
				Picker("How far back", selection: $choices.transactionMonths) {
					Text("This month").tag(UInt32(1))
					Text("Last 3 months").tag(UInt32(3))
					Text("Last 6 months").tag(UInt32(6))
					Text("Last 12 months").tag(UInt32(12))
				}
				.labelsHidden()
				.fixedSize()
				.disabled(!choices.includesTransactions)
				.accessibilityIdentifier("\(identifierPrefix).range")
			}
			SnapshotAmountsPicker(amounts: $choices.amounts)
			.accessibilityIdentifier("\(identifierPrefix).amounts")
			if choices.amounts == .percent {
				Text(Self.percentNote)
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
					.fixedSize(horizontal: false, vertical: true)
					.accessibilityIdentifier("\(identifierPrefix).percentNote")
				Text(choices.hideNotes ? Self.namesNote : Self.freeTextNote)
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
					.fixedSize(horizontal: false, vertical: true)
					.accessibilityIdentifier("\(identifierPrefix).freeTextNote")
			}
			HStack {
				SharedItemsButton(title: "Choose Accounts", groups: SharedItemGroup.accounts(names), leftOut: $choices.leftOutAccountIds)
					.accessibilityIdentifier("\(identifierPrefix).leaveOutAccounts")
				SharedItemsButton(title: "Choose Envelopes", groups: SharedItemGroup.envelopes(names), leftOut: $choices.leftOutCategoryIds)
					.accessibilityIdentifier("\(identifierPrefix).leaveOutCategories")
			}
			Text(Self.leftOutNote)
				.font(.text(.caption))
				.foregroundStyle(.textSecondary)
		}
	}
}

struct SnapshotAmountsPicker: View {
	@Binding var amounts: AiSnapshotAmounts

	var body: some View {
		Picker(SnapshotChoicesForm.amounts, selection: $amounts) {
			Text("Exact").tag(AiSnapshotAmounts.exact)
			Text("Nearest 10").tag(AiSnapshotAmounts.roundTo10)
			Text("Nearest 100").tag(AiSnapshotAmounts.roundTo100)
			Text("Percentages only").tag(AiSnapshotAmounts.percent)
		}
		.fixedSize()
	}
}

/// The accounts, or one group's envelopes: two groups can hold envelopes with the same name.
struct SharedItemGroup: Identifiable {
	struct Item: Identifiable {
		let id: String
		let name: String
	}

	let id: String
	let name: String?
	let items: [Item]

	static func accounts(_ names: BudgetNames) -> [SharedItemGroup] {
		[SharedItemGroup(id: "accounts", name: nil, items: names.accounts.map { Item(id: $0.id, name: $0.name) })].filter { !$0.items.isEmpty }
	}

	static func envelopes(_ names: BudgetNames) -> [SharedItemGroup] {
		names.categoryGroups.map { group in
			SharedItemGroup(id: group.id, name: group.name, items: group.envelopes.map { Item(id: $0.id, name: $0.name) })
		}.filter { !$0.items.isEmpty }
	}
}

/// A checkbox for each account or envelope, on while an AI app can read it.
struct SharedItems: View {
	let groups: [SharedItemGroup]
	@Binding var leftOut: [String]

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			ForEach(groups) { group in
				VStack(alignment: .leading, spacing: Spacing.s2) {
					if let name = group.name {
						Text(name)
							.font(.text(.caption))
							.foregroundStyle(.textSecondary)
							.accessibilityAddTraits(.isHeader)
					}
					ForEach(group.items) { item in
						Toggle(item.name, isOn: Binding(
							get: { !leftOut.contains(item.id) },
							set: { isShared in
								leftOut.removeAll { $0 == item.id }
								if !isShared { leftOut.append(item.id) }
								leftOut.sort()
							}
						))
						.fixedSize(horizontal: false, vertical: true)
					}
				}
			}
		}
		.font(.text(.body))
	}
}

private struct SharedItemsButton: View {
	let title: String
	let groups: [SharedItemGroup]
	@Binding var leftOut: [String]
	@State private var isShown = false

	private var rows: Int { groups.reduce(0) { $0 + $1.items.count + ($1.name == nil ? 0 : 1) } }

	var body: some View {
		Button(MagicMoneyWords.choose(title, leftOut: leftOut.count)) { isShown = true }
			.buttonStyle(.secondary)
			.disabled(groups.isEmpty)
			.veritasPopover(isPresented: $isShown, arrowEdge: .bottom) {
				ScrollView {
					SharedItems(groups: groups, leftOut: $leftOut)
						.padding(Spacing.s3)
						.frame(maxWidth: .infinity, alignment: .leading)
				}
				.frame(width: 260, height: min(CGFloat(rows) * 26 + 24, 320))
			}
	}
}
