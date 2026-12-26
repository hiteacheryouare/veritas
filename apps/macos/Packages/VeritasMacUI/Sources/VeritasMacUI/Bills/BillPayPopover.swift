import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Mark Paid…'s popover: the date, opened on today, and the amount, opened on
/// what the bill posts. Return marks it paid and Esc closes it.
struct BillPayPopover: View {
	static let width: CGFloat = 300
	static let labelWidth: CGFloat = 80

	/// As it was when the popover opened: a post pays that date and no other (docs/finance/bills.md BL-6 rule 10).
	@State private var card: BillCard
	let model: BillsModel
	let close: () -> Void
	@State private var field: AmountFieldModel
	@State private var date: Date
	@State private var isPaying = false
	@Environment(ToastCenter.self) private var toasts: ToastCenter?

	init(card: BillCard, model: BillsModel, close: @escaping () -> Void) {
		_card = State(initialValue: card)
		self.model = model
		self.close = close
		_field = State(initialValue: AmountFieldModel(amount: abs(card.postsAmount ?? 0), style: model.numberStyle, reader: model.reader))
		_date = State(initialValue: CivilDate.date(model.today) ?? AppClock.shared.now)
	}

	private var id: String { "bill.\(card.billId).pay" }
	private var hasMovedOn: Bool { !isPaying && model.card(card.billId).map { $0.date != card.date } ?? false }

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			Text(BillWords.payTitle(card.nameInSentence, isIncome: card.receives))
				.font(.text(.heading, weight: .semibold))
				.lineLimit(2)
				.fixedSize(horizontal: false, vertical: true)
			Grid(alignment: .leading, horizontalSpacing: Spacing.s2, verticalSpacing: Spacing.s2) {
				GridRow {
					Text(BillWords.paidOn(isIncome: card.receives))
						.foregroundStyle(.textSecondary)
						.frame(width: Self.labelWidth, alignment: .leading)
					DatePicker(BillWords.paidOn(isIncome: card.receives), selection: $date, displayedComponents: .date)
						.veritasDatePicker()
						.labelsHidden()
						.fixedSize()
						.accessibilityIdentifier("\(id).date")
				}
				GridRow {
					Text("Amount")
						.foregroundStyle(.textSecondary)
						.frame(width: Self.labelWidth, alignment: .leading)
					AmountTextField(field: field) { exit in
						switch exit {
						case .next, .done: markPaid()
						case .cancel: close()
						case .previous: break
						}
					}
					.frame(height: Size.controlSmall)
					.frame(maxWidth: .infinity)
				}
			}
			if !hasMovedOn, let clears = BillWords.clearsMissed(card.missedCount, dueToday: card.dueToday, isIncome: card.receives) {
				Text(clears)
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
					.fixedSize(horizontal: false, vertical: true)
			}
			if let message = hasMovedOn ? BillWords.payDateMovedOn(card.date, isIncome: card.receives) : field.problem ?? model.problem(for: card.billId) {
				ProblemNote(text: message)
					.accessibilityIdentifier("\(id).problem")
			}
			HStack(spacing: Spacing.s2) {
				Spacer(minLength: 0)
				Button("Cancel", role: .cancel, action: close)
					.buttonStyle(.secondary)
					.keyboardShortcut(.cancelAction)
					.accessibilityIdentifier("\(id).cancel")
				Button(BillWords.markPaid(isIncome: card.receives), action: markPaid)
					.buttonStyle(.primary)
					.keyboardShortcut(.defaultAction)
					.disabled(hasMovedOn)
					.reportsFrame("\(id).confirm")
					.accessibilityIdentifier("\(id).confirm")
			}
		}
		.font(.text(.body))
		.padding(Spacing.s4)
		.frame(width: Self.width)
		.onDisappear { model.forgetProblem(for: card.billId) }
		.containerIdentifier("popover.billPay")
	}

	private func markPaid() {
		guard !isPaying, !hasMovedOn, !NSEvent.isRepeatClick() else { return }
		isPaying = true
		Task {
			if let amount = await field.commit(), await model.payOfferingUndo(card, magnitude: abs(amount), date: CivilDate.text(date), toasts: toasts) {
				close()
			} else {
				isPaying = false
			}
		}
	}
}

/// Closes Mark Paid's popover when its card goes, so the keys that wait for it work again.
struct PayingFollowsCards: ViewModifier {
	@Binding var paying: BillCard?
	let model: BillsModel

	func body(content: Content) -> some View {
		content.onChange(of: model.cards.map(\.billId)) { _, cards in
			if let paying, !cards.contains(paying.billId) { self.paying = nil }
		}
	}
}
