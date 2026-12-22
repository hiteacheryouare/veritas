import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Every bill in one state group, as the mockup's columns. A row opens the
/// editor; a bill Actual holds in a shape Veritas can't show stays read-only.
struct BillList: View {
	let title: String?
	let bills: [BillSummary]
	let model: BillsModel

	/// Each column's widest. When the list is narrow the name gives first, down to `nameLeast`,
	/// then the others down to a share of their width. Amounts never give: they keep their figures.
	enum Column {
		static let name: CGFloat = 140
		static let nameLeast: CGFloat = 96
		static let amount: CGFloat = 190
		static let when: CGFloat = 170
		static let route: CGFloat = 190
		static let posting: CGFloat = 170
		static let last: CGFloat = 110
		static let more = Size.controlSmall
	}

	@AppStorage(BudgetPreferences.billsShowDetailsKey, store: AppPreferences.store) private var showsDetails = false

	private var isStopped: Bool { bills.contains { $0.state != .active } }
	private var showsPosting: Bool { showsDetails || isStopped }

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			if let title {
				SectionTitle(title)
			}
			if bills.isEmpty {
				EmptyState(titles: DelightWords.Empty.billsTitles, symbol: "calendar", message: DelightWords.Empty.billsMessage) {
					Button("New Bill") { model.startNew() }
						.buttonStyle(.primary)
						.controlSize(.large)
						.disabled(model.isReadOnly)
						.accessibilityIdentifier("bills.empty.action")
				}
				.accessibilityIdentifier("bills.empty")
			} else {
				header
				GroupedRows {
					ForEach(bills, id: \.id) { bill in
						BillRow(bill: bill, model: model, showsDetails: showsDetails)
						if bill.id != bills.last?.id {
							Divider().padding(.leading, Spacing.s4)
						}
					}
				}
			}
		}
	}

	private var header: some View {
		HStack(spacing: Spacing.s4) {
			Text("Bill").frame(minWidth: Column.nameLeast, maxWidth: .infinity, alignment: .leading)
			Text("Amount").fixedSize(horizontal: true, vertical: false).frame(maxWidth: Column.amount, alignment: .trailing)
			Text("When").billColumn(Column.when, alignment: .leading, keeping: 0.5)
			if showsDetails {
				Text("From → To").billColumn(Column.route, alignment: .leading, keeping: 0.5)
			}
			if showsPosting {
				Text(isStopped ? "State" : "Posting").billColumn(Column.posting, alignment: .leading, keeping: 0.4)
			}
			Text(isStopped ? "" : "Next").billColumn(Column.last, alignment: .trailing, keeping: 0.75)
			Color.clear.frame(width: Column.more)
		}
		.font(.text(.caption))
		.foregroundStyle(.textTertiary)
		.padding(.horizontal, Spacing.s4)
		.accessibilityHidden(true)
	}
}

private struct BillRow: View {
	let bill: BillSummary
	let model: BillsModel
	let showsDetails: Bool
	@Environment(ToastCenter.self) private var toasts: ToastCenter?

	/// MIG-6.2: the Veritas display name first, then Actual's, then the payee.
	private var name: String { bill.displayName ?? bill.name ?? bill.payeeName ?? "Unnamed bill" }
	private var isActive: Bool { bill.state == .active }
	private var canEdit: Bool { bill.draft != nil && !model.isReadOnly }
	private var amount: BillAmount? { bill.draft?.amount ?? bill.scheduledAmount.map { .exact(amount: $0) } }
	private var when: String { bill.draft.map { BillWords.schedule($0.date) } ?? bill.nextDate.map(BillWords.day) ?? "" }
	private var postsEstimate: Bool { bill.autoPost && amount?.isEstimate == true }
	private var posting: String {
		if !isActive { return BillWords.state(bill.state) }
		if postsEstimate { return "Auto-posts an estimate" }
		return bill.autoPost ? "Auto-post" : "Confirm first"
	}
	private var problem: String? {
		guard let problem = model.actionProblem, problem.billId == bill.id else { return nil }
		return problem.message
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s1) {
			HStack(spacing: Spacing.s4) {
				HStack(spacing: Spacing.s2) {
					if let icon = GoalIcon(bill.icon) {
						GoalIconView(icon: icon, size: 14)
					}
					Text(name)
						.font(.text(.body, weight: .semibold))
						.lineLimit(1)
				}
				.frame(minWidth: BillList.Column.nameLeast, maxWidth: .infinity, alignment: .leading)
				Group {
					if let amount {
						BillAmountLabel(amount: amount, isIncome: bill.isIncome, format: model.format)
							.fixedSize(horizontal: true, vertical: false)
					}
				}
				.frame(maxWidth: BillList.Column.amount, alignment: .trailing)
				Text(when)
					.foregroundStyle(.textSecondary)
					.lineLimit(1)
					.billColumn(BillList.Column.when, alignment: .leading, keeping: 0.5)
				if showsDetails {
					Text(model.route(bill))
						.foregroundStyle(.textSecondary)
						.lineLimit(1)
						.billColumn(BillList.Column.route, alignment: .leading, keeping: 0.5)
				}
				if showsDetails || !isActive {
					postingLabel
						.billColumn(BillList.Column.posting, alignment: .leading, keeping: 0.4)
				}
				Group {
					if isActive {
						Text(bill.nextDate.map(BillWords.day) ?? "")
							.font(.figures(.body))
							.foregroundStyle(.textSecondary)
							.lineLimit(1)
					} else {
						Button("Resume") { Task { await model.resume(bill.id) } }
							.buttonStyle(.ghost)
							.controlSize(.small)
							.disabled(model.isReadOnly)
							.accessibilityIdentifier("bill.\(bill.id).resume")
					}
				}
				.billColumn(BillList.Column.last, alignment: .trailing, keeping: 0.75)
				MoreMenu("More for \(name)", identifier: "bill.\(bill.id).more") { menu }
					.labelStyle(.iconOnly)
					.fixedSize()
					.frame(width: BillList.Column.more)
			}
			.frame(height: Size.row)
			if let problem {
				ProblemNote(text: problem)
					.padding(.bottom, Spacing.s2)
					.accessibilityIdentifier("bill.\(bill.id).problem")
			}
		}
		.font(.text(.body))
		.padding(.horizontal, Spacing.s4)
		.contentShape(.rect)
		.onTapGesture { if canEdit { Task { await model.edit(bill) } } }
		.contextMenu { menu }
		.accessibilityElement(children: .contain)
		.accessibilityLabel(accessibilityText)
		.accessibilityAddTraits(canEdit ? .isButton : [])
		.accessibilityIdentifier("bill.\(bill.id)")
	}

	@ViewBuilder private var postingLabel: some View {
		if isActive {
			Label {
				Text(posting)
			} icon: {
				Image(systemName: postsEstimate ? "exclamationmark.triangle" : bill.autoPost ? "bolt" : "hand.raised")
					.imageScale(.small)
			}
			.foregroundStyle(postsEstimate ? AnyShapeStyle(.moneyLow) : AnyShapeStyle(.textSecondary))
			.lineLimit(1)
		} else {
			Text(posting)
				.foregroundStyle(.textSecondary)
		}
	}

	@ViewBuilder private var menu: some View {
		if canEdit {
			Button("Edit…") { Task { await model.edit(bill) } }
		}
		if isActive {
			Button("Pause") { Task { await model.pause(bill.id) } }
				.disabled(model.isReadOnly)
			Button("End") {
				Task { if await model.end(bill.id) { toasts?.offerUndo("Ended \(name)", in: model.workspace) } }
			}
				.disabled(model.isReadOnly)
		} else {
			Button("Resume") { Task { await model.resume(bill.id) } }
				.disabled(model.isReadOnly)
		}
	}

	private var accessibilityText: String {
		let amountWords = amount.map { BillAmountLabel.words($0, isIncome: bill.isIncome, format: model.format) }
		let next = isActive ? bill.nextDate.map { "next \(BillWords.day($0))" } : nil
		return [name, amountWords, when, model.route(bill), posting, next].compactMap(\.self).joined(separator: ", ")
	}
}

extension View {
	/// A bill column at its width, narrowing to `share` of it when the list is narrow.
	func billColumn(_ width: CGFloat, alignment: Alignment, keeping share: CGFloat = 0.6) -> some View {
		frame(minWidth: width * share, maxWidth: width, alignment: alignment)
	}
}

/// One-time bills that have run and ended bills, behind a disclosure that
/// starts closed and stays as the user left it.
struct EndedBills: View {
	let bills: [BillSummary]
	let model: BillsModel
	@AppStorage("billsEndedExpanded") private var isExpanded = false

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			Button {
				Motion.perform(.fast) { isExpanded.toggle() }
			} label: {
				HStack(spacing: Spacing.s1) {
					Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
						.imageScale(.small)
						.font(.text(.caption, weight: .semibold))
						.foregroundStyle(.textTertiary)
						.frame(width: 12)
					SectionTitle("Ended")
					Text("\(bills.count)")
						.font(.figures(.body))
						.foregroundStyle(.textSecondary)
				}
				.contentShape(.rect)
			}
			.buttonStyle(.plain)
			.accessibilityLabel("Ended, \(bills.count)")
			.accessibilityValue(isExpanded ? "expanded" : "collapsed")
			.accessibilityIdentifier("bills.ended")
			if isExpanded {
				BillList(title: nil, bills: bills, model: model)
					.motionTransition(.reveal)
			}
		}
		.motion(.fast, value: isExpanded)
	}
}
