import AppKit
import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Every unpaid occurrence in the next 60 days, oldest first, one group per month.
struct BillTimeline: View {
	let model: BillsModel
	var showsDetails = false
	@State private var widths = BillColumnWidths()

	var body: some View {
		let routeWidth = showsDetails ? routeWidth : 0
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
							TimelineRow(item: item, model: model, routeWidth: routeWidth, widths: widths)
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
	let widths: BillColumnWidths

	private var bill: BillSummary? { model.bill(item.billId) }
	private var name: String { item.name ?? item.payeeName ?? "Unnamed bill" }
	private var amount: BillAmount? { item.amount ?? item.scheduledAmount.map { .exact(amount: $0) } }
	private var look: BillLook { BillLook(item) }

	var body: some View {
		HStack(spacing: Spacing.s4) {
			Text(BillWords.day(item.date))
				.font(.figures(.body))
				.frame(width: 64, alignment: .leading)
			Text(name)
				.font(.text(.body, weight: .medium))
				.lineLimit(1)
				.frame(maxWidth: .infinity, alignment: .leading)
			if routeWidth > 0 {
				Text(bill.map(model.route) ?? "")
					.foregroundStyle(.textSecondary)
					.lineLimit(1)
					.frame(width: routeWidth, alignment: .leading)
			}
			Group {
				if let amount {
					TimelineMoney(amount: amount, look: look, format: model.format)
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
		.accessibilityLabel([BillWords.day(item.date), name, amount.map { BillWords.amountSpoken($0, isIncome: item.isIncome, format: model.format) }, look.word].compactMap(\.self).joined(separator: ", "))
		.accessibilityIdentifier("timeline.\(item.billId).\(item.date)")
	}
}

/// A timeline row's amount with its state's icon and word, in the state's ink.
private struct TimelineMoney: View {
	let amount: BillAmount
	let look: BillLook
	let format: MoneyFormat

	var body: some View {
		let words = BillWords.amount(amount, format: format)
		HStack(spacing: Spacing.s1) {
			if let symbol = look.symbol {
				Image(systemName: symbol)
					.imageScale(.small)
					.font(.text(.caption, weight: .semibold))
			}
			if let qualifier = words.qualifier {
				Text(qualifier)
					.foregroundStyle(.textSecondary)
			}
			Text(words.figures)
				.font(.figures(.body, weight: .medium))
			if look != .due, let word = look.word {
				Text(word)
					.font(.text(.caption))
			}
		}
		.foregroundStyle(look.ink)
		.lineLimit(1)
	}
}

/// The timeline's amount column is as wide as its widest amount, so the room
/// it doesn't need goes to the names.
struct BillColumnWidths: Equatable {
	var amount: CGFloat = 0

	struct Key: PreferenceKey {
		static let defaultValue = BillColumnWidths()
		static func reduce(value: inout BillColumnWidths, nextValue: () -> BillColumnWidths) {
			let next = nextValue()
			value.amount = max(value.amount, next.amount)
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
