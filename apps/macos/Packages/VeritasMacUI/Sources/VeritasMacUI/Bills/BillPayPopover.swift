import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Mark Paid…'s popover: the date, opened on today, and the amount, opened on
/// what the bill posts. Return marks it paid and Esc closes it.
struct BillPayPopover: View {
	static let width: CGFloat = 300
	static let labelWidth: CGFloat = 80

	let card: BillCard
	let model: BillsModel
	let close: () -> Void
	@State private var field: AmountFieldModel
	@State private var date: Date
	@State private var isPaying = false
	@Environment(ToastCenter.self) private var toasts: ToastCenter?

	init(card: BillCard, model: BillsModel, close: @escaping () -> Void) {
		self.card = card
		self.model = model
		self.close = close
		_field = State(initialValue: AmountFieldModel(amount: abs(card.postsAmount ?? 0), style: model.numberStyle, reader: model.reader))
		_date = State(initialValue: CivilDate.date(model.today) ?? AppClock.shared.now)
	}

	private var id: String { "bill.\(card.billId).pay" }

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
			if let clears = BillWords.clearsMissed(card.missedCount, dueToday: card.dueToday, isIncome: card.receives) {
				Text(clears)
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
					.fixedSize(horizontal: false, vertical: true)
			}
			if let message = field.problem ?? model.problem(for: card.billId) {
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
		guard !isPaying, !NSEvent.isRepeatClick() else { return }
		isPaying = true
		Task {
			defer { isPaying = false }
			guard let amount = await field.commit() else { return }
			if await model.payOfferingUndo(card, magnitude: abs(amount), date: CivilDate.text(date), toasts: toasts) {
				close()
			}
		}
	}
}

/// Closes Mark Paid's popover when its card goes, so the keys that wait for it work again.
struct PayingFollowsCards: ViewModifier {
	@Binding var paying: String?
	let model: BillsModel

	func body(content: Content) -> some View {
		content.onChange(of: model.cards.map(\.billId)) { _, cards in
			if let paying, !cards.contains(paying) { self.paying = nil }
		}
	}
}
