import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// The redaction choices, as the share sheet and the bridge's settings both show them.
struct SnapshotChoicesForm: View {
	static let leftOutNote = "Accounts and envelopes you leave out drop off the lists but still count in the totals."
	static let percentNote = "Percentages hide the amounts but not how your money is divided, so one real amount is enough for an AI app to work out the rest."
	static let freeTextNote = "Names and notes go in as you wrote them, including any amounts in them. Hide notes leaves the notes out."
	static let namesNote = "Names go in as you wrote them, including any amounts in them."

	@Binding var choices: SnapshotChoices
	let names: BudgetNames
	let identifierPrefix: String
	@State private var showsMore = false

	private var accounts: [LeaveOutItem] {
		names.accounts.map { LeaveOutItem(id: $0.id, name: $0.name) }
	}

	private var categories: [LeaveOutItem] {
		names.categoryGroups.flatMap(\.envelopes).map { LeaveOutItem(id: $0.id, name: $0.name) }
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			Toggle("Hide payee names", isOn: $choices.hidePayees)
				.accessibilityIdentifier("\(identifierPrefix).hidePayees")
			Toggle("Hide notes", isOn: $choices.hideNotes)
				.accessibilityIdentifier("\(identifierPrefix).hideNotes")
			HStack {
				Toggle("Transactions", isOn: $choices.includesTransactions)
					.accessibilityIdentifier("\(identifierPrefix).transactions")
				Picker("Range", selection: $choices.transactionMonths) {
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
			MoreOptions(identifier: "\(identifierPrefix).options", isExpanded: $showsMore) {
				Picker("Amounts", selection: $choices.amounts) {
					Text("Exact").tag(AiSnapshotAmounts.exact)
					Text("Nearest 10").tag(AiSnapshotAmounts.roundTo10)
					Text("Nearest 100").tag(AiSnapshotAmounts.roundTo100)
					Text("Percentages only").tag(AiSnapshotAmounts.percent)
				}
				.fixedSize()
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
					LeaveOutPicker(title: "Leave Out Accounts", items: accounts, selection: $choices.leftOutAccountIds)
						.accessibilityIdentifier("\(identifierPrefix).leaveOutAccounts")
					LeaveOutPicker(title: "Leave Out Envelopes", items: categories, selection: $choices.leftOutCategoryIds)
						.accessibilityIdentifier("\(identifierPrefix).leaveOutCategories")
				}
				Text(Self.leftOutNote)
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
			}
		}
		.onAppear {
			if choices.amounts != .exact || !choices.leftOutAccountIds.isEmpty || !choices.leftOutCategoryIds.isEmpty {
				showsMore = true
			}
		}
	}
}

private struct LeaveOutItem: Identifiable, Hashable {
	let id: String
	let name: String
}

private struct LeaveOutPicker: View {
	let title: String
	let items: [LeaveOutItem]
	@Binding var selection: [String]
	@State private var isShown = false

	private var summary: String {
		selection.isEmpty ? title : "\(title) (\(selection.count))"
	}

	var body: some View {
		Button(summary) { isShown = true }
			.buttonStyle(.secondary)
			.disabled(items.isEmpty)
			.veritasPopover(isPresented: $isShown, arrowEdge: .bottom) {
				ScrollView {
					VStack(alignment: .leading, spacing: Spacing.s2) {
						ForEach(items) { item in
							Toggle(item.name, isOn: Binding(
								get: { selection.contains(item.id) },
								set: { isOn in
									selection.removeAll { $0 == item.id }
									if isOn { selection.append(item.id) }
									selection.sort()
								}
							))
						}
					}
					.padding(Spacing.s3)
					.frame(maxWidth: .infinity, alignment: .leading)
				}
				.frame(width: 260, height: min(CGFloat(items.count) * 26 + 24, 320))
			}
	}
}
