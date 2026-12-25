import AppKit
import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// One occurrence in the upcoming tray. Paid opens the amount and date in
/// place; Return there marks it paid and Esc puts the row back.
struct UpcomingRow: View {
	let item: UpcomingBill
	let model: BillsModel
	let isSelected: Bool
	let isPaying: Bool
	let openPay: () -> Void
	let closePay: () -> Void
	let routeWidth: CGFloat
	let widths: BillColumnWidths
	let stacksRoute: Bool
	@State private var confirmsPostToday = false

	static let payFormWidth: CGFloat = 546
	static let dateWidth: CGFloat = 76

	/// The route moves under the name, for every row, when the widest name and the
	/// route column don't both fit beside the date, amount and actions. The name is
	/// measured in AppKit and drawn in SwiftUI, so it keeps a point to spare.
	static func stacksRoute(rowWidth: CGFloat, nameWidth: CGFloat, routeWidth: CGFloat, widths: BillColumnWidths) -> Bool {
		let besides = 2 * Spacing.s4 + dateWidth + widths.amount + widths.actions + 4 * Spacing.s4
		return rowWidth > 0 && rowWidth - besides < nameWidth + 1 + routeWidth
	}

	static func nameWidth(_ names: [String]) -> CGFloat {
		let font = NSFont.systemFont(ofSize: TextSize.body.rawValue, weight: .semibold)
		return ceil(names.map { NSAttributedString(string: $0, attributes: [.font: font]).size().width }.max() ?? 0)
	}
	@Environment(ToastCenter.self) private var toasts: ToastCenter?

	private var bill: BillSummary? { model.bill(item.billId) }
	private var name: String { Self.name(item) }
	static func name(_ item: UpcomingBill) -> String { item.name ?? item.payeeName ?? "Unnamed bill" }
	private var route: String { bill.map(model.route) ?? "" }
	private var problem: String? {
		guard let problem = model.actionProblem, problem.billId == item.billId else { return nil }
		return problem.message
	}

	private var amount: BillAmount? {
		bill?.draft?.amount ?? item.scheduledAmount.map { .exact(amount: $0) }
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			HStack(spacing: Spacing.s4) {
				VStack(alignment: .leading, spacing: Spacing.s0) {
					Text(BillWords.day(item.date))
						.font(.figures(.body, weight: .semibold))
					Text(BillWords.status(item.status, isIncome: item.isIncome))
						.font(.text(.caption))
						.foregroundStyle(item.status == .missed ? AnyShapeStyle(.danger) : AnyShapeStyle(.textSecondary))
				}
				.frame(width: Self.dateWidth, alignment: .leading)
				VStack(alignment: .leading, spacing: Spacing.s0) {
					Text(name)
						.font(.text(.body, weight: .semibold))
						.lineLimit(1)
						.reportsFrame("upcoming.\(item.billId).name")
					if stacksRoute, !isPaying, !route.isEmpty {
						Text(route)
							.font(.text(.caption))
							.foregroundStyle(.textSecondary)
							.lineLimit(1)
					}
				}
				.frame(maxWidth: .infinity, alignment: .leading)
				if isPaying {
					PayForm(item: item, model: model, close: closePay)
				} else {
					if !stacksRoute {
						Text(route)
							.foregroundStyle(.textSecondary)
							.lineLimit(1)
							.frame(width: routeWidth, alignment: .leading)
					}
					Group {
						if let amount {
							BillAmountLabel(amount: amount, isIncome: item.isIncome, format: model.format, weight: .semibold)
								.fixedSize(horizontal: true, vertical: false)
								.measuresBillColumn(\.amount)
								.reportsFrame("upcoming.\(item.billId).amount")
						}
					}
					.frame(minWidth: widths.amount, alignment: .trailing)
					HStack(spacing: Spacing.s2) {
						Button(BillWords.paid(isIncome: item.isIncome), action: openPay)
							.buttonStyle(.ghost)
							.controlSize(.small)
							.fixedSize()
							.reportsFrame("upcoming.\(item.billId).paid")
							.accessibilityIdentifier("upcoming.\(item.billId).paid")
						actions
					}
					.disabled(model.isReadOnly)
					.fixedSize()
					.measuresBillColumn(\.actions)
					.frame(minWidth: widths.actions, alignment: .trailing)
				}
			}
			if let problem {
				ProblemNote(text: problem)
					.padding(.leading, Self.dateWidth + Spacing.s4)
					.accessibilityIdentifier("upcoming.\(item.billId).problem")
			}
		}
		.font(.text(.body))
		.padding(.horizontal, Spacing.s4)
		.padding(.vertical, isPaying ? Spacing.s3 : Spacing.s2)
		.frame(minHeight: 52)
		.background(isPaying || isSelected ? AnyShapeStyle(.accentSoft) : AnyShapeStyle(.clear))
		.motion(.fast, value: isSelected)
		.accessibilityElement(children: .contain)
		.accessibilityLabel("\(name), \(BillWords.day(item.date)), \(BillWords.status(item.status, isIncome: item.isIncome))")
		.accessibilityAddTraits(isSelected ? .isSelected : [])
		.accessibilityIdentifier("upcoming.\(item.billId)")
		.takeoverConfirm(BillWords.postTodayConfirm(item.date, isIncome: item.isIncome), isPresented: $confirmsPostToday) {
			ConfirmButton("Post Today") { postToday() }
		}
	}

	/// Paying today counts the occurrence only when the core says so; otherwise ask first.
	private func requestPostToday() {
		if item.paidTodayCounts {
			postToday()
		} else {
			confirmsPostToday = true
		}
	}

	private func postToday() {
		Task { await model.postNow(item.billId, datedToday: true) }
	}

	private var actions: some View {
		MoreMenu("More for \(name)", identifier: "upcoming.\(item.billId).more") {
			Button("Skip") { Task { await model.skip(item.billId) } }
			if item.date != model.today {
				Button(BillWords.postFor(item.date)) { Task { await model.postNow(item.billId, datedToday: false) } }
			}
			Button("Post Today") { requestPostToday() }
			Divider()
			Button("Pause") { Task { await model.pause(item.billId) } }
			Button("End") {
				Task { await model.endOfferingUndo(item.billId, toasts: toasts) }
			}
		}
		.labelStyle(.iconOnly)
		.fixedSize()
	}
}

/// Paid's amount, opened on the scheduled amount, and its date, opened on today.
private struct PayForm: View {
	let item: UpcomingBill
	let model: BillsModel
	let close: () -> Void
	@State private var field: AmountFieldModel
	@State private var date: Date

	init(item: UpcomingBill, model: BillsModel, close: @escaping () -> Void) {
		self.item = item
		self.model = model
		self.close = close
		_field = State(initialValue: AmountFieldModel(amount: abs(item.scheduledAmount ?? 0), style: model.numberStyle, reader: model.reader))
		_date = State(initialValue: CivilDate.date(model.today) ?? AppClock.shared.now)
	}

	var body: some View {
		VStack(alignment: .trailing, spacing: Spacing.s1) {
			fields
			if let problem = field.problem {
				ProblemNote(text: problem)
			}
		}
		.frame(maxWidth: UpcomingRow.payFormWidth, alignment: .trailing)
	}

	private var fields: some View {
		HStack(spacing: Spacing.s2) {
			DatePicker(BillWords.paidOn(isIncome: item.isIncome), selection: $date, displayedComponents: .date)
				.veritasDatePicker()
				.labelsHidden()
				.fixedSize()
				.accessibilityIdentifier("upcoming.\(item.billId).date")
			AmountTextField(field: field) { exit in
				switch exit {
				case .next, .done: markPaid()
				case .cancel: close()
				case .previous: break
				}
			}
			.frame(width: 120, height: Size.controlSmall)
			Button(BillWords.markPaid(isIncome: item.isIncome), action: markPaid)
				.buttonStyle(.primary)
				.controlSize(.small)
				.fixedSize()
				.reportsFrame("upcoming.\(item.billId).markPaid")
				.accessibilityIdentifier("upcoming.\(item.billId).markPaid")
			Button("Cancel", action: close)
				.buttonStyle(.secondary)
				.controlSize(.small)
				.fixedSize()
				.accessibilityIdentifier("upcoming.\(item.billId).cancelPay")
		}
	}

	private func markPaid() {
		Task {
			guard let amount = await field.commit() else { return }
			if await model.pay(item, magnitude: abs(amount), date: CivilDate.text(date)) {
				close()
			}
		}
	}
}
