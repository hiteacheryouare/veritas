import AppKit
import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Every unpaid occurrence in the next 60 days, oldest first, one group per month.
struct BillTimeline: View {
	let model: BillsModel
	@State private var widths = BillColumnWidths()

	var body: some View {
		let routeWidth = routeWidth
		let showsStatus = model.timeline.contains { $0.status != .upcoming }
		VStack(alignment: .leading, spacing: Spacing.s5) {
			if model.timeline.isEmpty {
				Moment("Nothing due in the next 60 days", emoji: "🎉")
					.font(.text(.body))
					.foregroundStyle(.textSecondary)
					.padding(.leading, Spacing.s1)
			}
			ForEach(model.timelineMonths, id: \.month) { month in
				VStack(alignment: .leading, spacing: Spacing.s2) {
					SectionTitle(BillWords.month(month.month))
					GroupedRows {
						ForEach(Array(month.bills.enumerated()), id: \.offset) { index, item in
							TimelineRow(item: item, model: model, routeWidth: routeWidth, showsStatus: showsStatus, widths: widths)
							if index < month.bills.count - 1 {
								Divider().padding(.leading, Spacing.s4)
							}
						}
					}
				}
			}
		}
		.onPreferenceChange(BillColumnWidths.Key.self) { widths = $0 }
		.accessibilityElement(children: .contain)
		.accessibilityIdentifier("bills.timeline")
	}

	private var routeWidth: CGFloat {
		Self.routeWidth(model.timeline.compactMap { model.bill($0.billId).map(model.route) })
	}

	/// The route column is as wide as the widest route shown, up to `widestRoute`,
	/// so short routes leave the room to the names.
	static func routeWidth(_ routes: [String]) -> CGFloat {
		let font = NSFont.systemFont(ofSize: TextSize.body.rawValue)
		let widest = routes.map { NSAttributedString(string: $0, attributes: [.font: font]).size().width }.max() ?? 0
		return min(ceil(widest), widestRoute)
	}

	static let widestRoute: CGFloat = 210
}

private struct TimelineRow: View {
	let item: UpcomingBill
	let model: BillsModel
	let routeWidth: CGFloat
	let showsStatus: Bool
	let widths: BillColumnWidths

	private var bill: BillSummary? { model.bill(item.billId) }
	private var name: String { item.name ?? item.payeeName ?? "Unnamed bill" }
	private var amount: BillAmount? { bill?.draft?.amount ?? item.scheduledAmount.map { .exact(amount: $0) } }

	var body: some View {
		HStack(spacing: Spacing.s4) {
			Text(BillWords.day(item.date))
				.font(.figures(.body))
				.frame(width: 64, alignment: .leading)
			Text(name)
				.font(.text(.body, weight: .medium))
				.lineLimit(1)
				.frame(maxWidth: .infinity, alignment: .leading)
			Text(bill.map(model.route) ?? "")
				.foregroundStyle(.textSecondary)
				.lineLimit(1)
				.frame(width: routeWidth, alignment: .leading)
			if showsStatus {
				Text(item.status == .upcoming ? "" : BillWords.status(item.status, isIncome: item.isIncome))
					.font(.text(.caption))
					.foregroundStyle(item.status == .missed ? AnyShapeStyle(.danger) : AnyShapeStyle(.textSecondary))
					.fixedSize()
					.measuresBillColumn(\.status)
					.frame(width: widths.status, alignment: .leading)
			}
			Group {
				if let amount {
					BillAmountLabel(amount: amount, isIncome: item.isIncome, format: model.format)
						.fixedSize(horizontal: true, vertical: false)
						.measuresBillColumn(\.amount)
				}
			}
			.frame(width: widths.amount, alignment: .trailing)
		}
		.font(.text(.body))
		.padding(.horizontal, Spacing.s4)
		.frame(height: Size.rowDense + Spacing.s2)
		.contentShape(.rect)
		.onTapGesture {
			if let bill, bill.draft != nil, !model.isReadOnly { Task { await model.edit(bill) } }
		}
		.accessibilityElement(children: .ignore)
		.accessibilityLabel([BillWords.day(item.date), name, amount.map { BillAmountLabel.words($0, isIncome: item.isIncome, format: model.format) }].compactMap(\.self).joined(separator: ", "))
		.accessibilityIdentifier("timeline.\(item.billId).\(item.date)")
	}
}

/// A bill list's status, amount and actions columns are as wide as the widest
/// cell shown, so the room they don't need goes to the names.
struct BillColumnWidths: Equatable {
	var status: CGFloat = 0
	var amount: CGFloat = 0
	var actions: CGFloat = 0

	struct Key: PreferenceKey {
		static let defaultValue = BillColumnWidths()
		static func reduce(value: inout BillColumnWidths, nextValue: () -> BillColumnWidths) {
			let next = nextValue()
			value.status = max(value.status, next.status)
			value.amount = max(value.amount, next.amount)
			value.actions = max(value.actions, next.actions)
		}
	}
}

extension View {
	/// Reports this cell's width as a candidate for `column`'s width.
	func measuresBillColumn(_ column: WritableKeyPath<BillColumnWidths, CGFloat>) -> some View {
		background {
			GeometryReader { proxy in
				Color.clear.preference(key: BillColumnWidths.Key.self, value: {
					var widths = BillColumnWidths()
					widths[keyPath: column] = ceil(proxy.size.width)
					return widths
				}())
			}
		}
	}
}
