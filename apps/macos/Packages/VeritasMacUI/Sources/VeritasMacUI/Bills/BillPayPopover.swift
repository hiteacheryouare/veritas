import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Mark Paid…'s popover: the date, opened on today, and the amount, opened on what the card
/// shows. An amount that falls short asks about the rest. Return marks it paid and Esc closes it.
struct BillPayPopover: View {
	static let width = Size.popover
	static let labelWidth: CGFloat = 80

	@State private var pay: BillPayModel
	let model: BillsModel
	let close: () -> Void
	@State private var press = SavePress()
	@Environment(ToastCenter.self) private var toasts: ToastCenter?

	init(card: BillCard, model: BillsModel, close: @escaping () -> Void) {
		self.init(pay: BillPayModel(card: card, model: model), model: model, close: close)
	}

	init(pay: BillPayModel, model: BillsModel, close: @escaping () -> Void) {
		_pay = State(initialValue: pay)
		self.model = model
		self.close = close
	}

	private var card: BillCard { pay.card }
	private var id: String { "bill.\(card.billId).pay" }
	private var hasMovedOn: Bool { !press.isBusy && model.card(card.billId).map { $0.date != card.date } ?? false }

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
					DatePicker(BillWords.paidOn(isIncome: card.receives), selection: $pay.date, displayedComponents: .date)
						.veritasDatePicker()
						.labelsHidden()
						.fixedSize()
						.accessibilityIdentifier("\(id).date")
				}
				GridRow {
					Text("Amount")
						.foregroundStyle(.textSecondary)
						.frame(width: Self.labelWidth, alignment: .leading)
					AmountTextField(field: pay.amount) { exit in
						switch exit {
						case .next, .done: markPaid()
						case .cancel: cancel()
						case .previous: break
						}
					}
					.frame(height: Size.controlSmall)
					.frame(maxWidth: .infinity)
				}
			}
			if !hasMovedOn {
				if let pays = BillWords.pays(pay.namedDates, isIncome: card.receives, today: model.today) {
					Text(pays)
						.font(.text(.caption))
						.foregroundStyle(.textSecondary)
						.fixedSize(horizontal: false, vertical: true)
						.accessibilityIdentifier("\(id).pays")
				}
				if let short = pay.preview?.short {
					VStack(alignment: .leading, spacing: Spacing.s2) {
						Text(BillWords.theOther(model.format.amount(short)))
						BillRestPicker(rest: $pay.rest, isIncome: card.receives, title: BillWords.theOther(model.format.amount(short)), identifier: "\(id).rest", fills: true)
					}
				}
			}
			if let message = problem {
				ProblemNote(text: message)
					.accessibilityIdentifier("\(id).problem")
			}
			SaveStopLine(press: press)
			HStack(spacing: Spacing.s2) {
				Spacer(minLength: 0)
				Button("Cancel", role: .cancel, action: cancel)
					.buttonStyle(.secondary)
					.keyboardShortcut(.cancelAction)
					.accessibilityIdentifier("\(id).cancel")
				SaveButton(BillWords.markPaid(isIncome: card.receives), press: press, action: markPaid)
					.buttonStyle(.primary)
					.keyboardShortcut(.defaultAction)
					.disabled(hasMovedOn)
					.reportsFrame("\(id).confirm")
					.accessibilityIdentifier("\(id).confirm")
			}
		}
		.font(.text(.body))
		.motion(.settle, value: pay.preview?.short == nil)
		.padding(Spacing.s4)
		.frame(width: Self.width)
		.readsBeforeSaving(pay.linesToRead, $press)
		.task(id: pay.key) { await pay.follow() }
		.onDisappear { model.payingEnded(card) }
		.containerIdentifier("popover.billPay")
	}

	private var problem: String? {
		hasMovedOn ? BillWords.payDateMovedOn(card.date, isIncome: card.receives) : pay.amount.problem ?? model.problem(for: card.billId)
	}

	private func cancel() {
		if press.mayLeave() { close() }
	}

	private func markPaid() {
		guard !hasMovedOn else { return }
		$press.save(BillWords.markPaid(isIncome: card.receives), lines: { pay.linesToRead }, why: { problem }) {
			await model.payOfferingUndo(pay, having: $0, toasts: toasts)
		} then: { _ in close() }
	}
}

/// What becomes of the part an amount leaves unpaid (LN-5.1).
struct BillRestPicker: View {
	@Binding var rest: BillRest
	let isIncome: Bool
	let title: String
	let identifier: String
	var fills = false

	var body: some View {
		Picker(title, selection: $rest) {
			ForEach([BillRest.stillDue, .thatsAll], id: \.self) { Text(BillWords.rest($0, isIncome: isIncome)).tag($0) }
		}
		.segmentedChoice(fills: fills)
		.accessibilityIdentifier(identifier)
	}
}

/// One coming date's own amount, from its ⋯ (LN-5.9).
struct BillAmountPopover: View {
	let amending: BillsModel.Amending
	let model: BillsModel
	@State private var field: AmountFieldModel
	@State private var isSaving = false

	init(amending: BillsModel.Amending, model: BillsModel) {
		self.amending = amending
		self.model = model
		_field = State(initialValue: AmountFieldModel(amount: amending.amount, style: model.numberStyle, reader: model.reader))
	}

	private var id: String { "bill.\(amending.billId).amount" }

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			Text(BillWords.amountTitle(amending.name, on: amending.date))
				.font(.text(.heading, weight: .semibold))
				.lineLimit(2)
				.fixedSize(horizontal: false, vertical: true)
			HStack(spacing: Spacing.s2) {
				Text("Amount")
					.foregroundStyle(.textSecondary)
					.frame(width: BillPayPopover.labelWidth, alignment: .leading)
				AmountTextField(field: field) { exit in
					switch exit {
					case .next, .done: save()
					case .cancel: close()
					case .previous: break
					}
				}
				.frame(height: Size.controlSmall)
				.frame(maxWidth: .infinity)
			}
			if let problem = field.problem ?? model.problem(for: amending.billId) {
				ProblemNote(text: problem)
					.accessibilityIdentifier("\(id).problem")
			}
			HStack(spacing: Spacing.s2) {
				Spacer(minLength: 0)
				Button("Cancel", role: .cancel, action: close)
					.buttonStyle(.secondary)
					.keyboardShortcut(.cancelAction)
				Button("Save", action: save)
					.buttonStyle(.primary)
					.keyboardShortcut(.defaultAction)
					.accessibilityIdentifier("\(id).save")
			}
		}
		.font(.text(.body))
		.padding(Spacing.s4)
		.frame(width: BillPayPopover.width)
		.onDisappear { model.forgetProblem(for: amending.billId) }
		.containerIdentifier("popover.billAmount")
	}

	private func close() { model.amendingEnded(amending) }

	private func save() {
		guard !isSaving, !NSEvent.isRepeatClick() else { return }
		isSaving = true
		Task {
			if let amount = await field.commit(), await model.setAmount(abs(amount), of: amending.billId, on: amending.date) {
				close()
			} else {
				isSaving = false
			}
		}
	}
}

extension View {
	/// Changing one date's amount, under the ⋯ that asked for it.
	func amendsBill(from source: String, in model: BillsModel) -> some View {
		veritasPopover(isPresented: Binding(get: { model.amending?.source == source }, set: { if !$0, model.amending?.source == source { model.amending = nil } }), arrowEdge: .bottom) {
			if let amending = model.amending { BillAmountPopover(amending: amending, model: model) }
		}
	}
}

/// Mark Paid for a bill that divides its money, which needs more than a popover holds and opens
/// once its lines are known, so it never grows as they arrive. It also closes either one when
/// its card goes, so the keys that wait for it work again.
struct PayingFollowsCards: ViewModifier {
	@Binding var paying: BillCard?
	let model: BillsModel
	@State private var pay: BillPayModel?

	func body(content: Content) -> some View {
		content
			.task(id: paying) {
				guard let paying, paying.divides else {
					pay = nil
					return
				}
				let opening = BillPayModel(card: paying, model: model)
				await opening.refresh()
				if !Task.isCancelled { pay = opening }
			}
			.onChange(of: model.cards.map(\.billId)) { _, cards in
				if let paying, !cards.contains(paying.billId) { self.paying = nil }
			}
			.takeover(item: Binding(get: { paying?.divides == true && paying?.billId == pay?.card.billId ? pay : nil }, set: { if $0 == nil { paying = nil } }), size: .medium) {
				BillPaySheet(pay: $0, model: model)
			}
	}
}
