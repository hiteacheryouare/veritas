import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Mark Paid for a bill with lines or one that pays a loan (LN-3, LN-16): the date and amount, then how it divides.
struct BillPaySheet: View {
	@State private var pay: BillPayModel
	let model: BillsModel
	@State private var press = SavePress()
	@Environment(ToastCenter.self) private var toasts: ToastCenter?
	@Environment(\.dismissTakeover) private var dismiss

	init(pay: BillPayModel, model: BillsModel) {
		_pay = State(initialValue: pay)
		self.model = model
	}

	private var card: BillCard { pay.card }
	private var id: String { "bill.\(card.billId).pay" }

	var body: some View {
		TakeoverDialog(BillWords.payTitle(card.nameInSentence, isIncome: card.receives)) {
			VStack(alignment: .leading, spacing: Spacing.s4) {
				facts
				if let pays = BillWords.pays(pay.namedDates, isIncome: card.receives, today: model.today) {
					caption(pays).accessibilityIdentifier("\(id).pays")
				}
				ForEach(pay.sections) { section($0) }
				ForEach(pay.preview?.asks ?? [], id: \.loanAccountId) { question in
					LoanSidePicker(question: question, answers: $pay.sides, format: model.format)
				}
				if !pay.principalToBudget.isEmpty {
					Toggle(BillWords.budget(pay.principalToBudget, format: model.format), isOn: $pay.budgetsPrincipal)
						.toggleStyle(.checkbox).veritasToggle()
						.accessibilityIdentifier("\(id).budget")
				}
				if let message = problem {
					ProblemNote(text: message)
						.accessibilityIdentifier("\(id).problem")
						.revealsInDialog("\(id).problem")
				}
			}
			.font(.text(.body))
			.motion(.settle, value: pay.preview?.short == nil)
		} footer: {
			Button("Cancel", role: .cancel) { dismiss() }
				.buttonStyle(.secondary)
				.accessibilityIdentifier("\(id).cancel")
			if let twice = pay.countedTwice.first {
				let loans = pay.countedTwice.count
				let keep = loans == 1 ? pay.interestWords.keep(twice.interest) : InterestWords.keepAsTyped(loans: loans)
				let use = loans == 1 ? pay.interestWords.use(twice.twice.newInterest) : InterestWords.useNewInterest(loans: loans)
				SaveButton(keep, press: press) { markPaid(keep, isNamed: false) }
					.buttonStyle(.secondary)
					.disabled(!pay.takesPress)
					.accessibilityIdentifier("\(id).keepTyped")
				SaveButton(use, press: press) { markPaid(use, isNamed: false, usingNewInterest: true) }
					.buttonStyle(.primary)
					.keyboardShortcut(.defaultAction)
					.disabled(!pay.canUseNewInterest && (pay.canSave || !pay.takesPress))
					.accessibilityIdentifier("\(id).useNew")
			} else {
				let title = BillWords.markPaid(isIncome: card.receives)
				SaveButton(title, press: press) { markPaid(title) }
					.buttonStyle(.primary)
					.keyboardShortcut(.defaultAction)
					.disabled(!pay.takesPress)
					.accessibilityIdentifier("\(id).confirm")
			}
		}
		.readsBeforeSaving(pay.linesToRead, $press)
		.task(id: pay.key) { await pay.follow() }
		.tracksUnsavedEdits([pay.date, pay.amount.text, pay.hasOwnLines, pay.budgetsPrincipal])
		.onDisappear { model.payingEnded(card) }
		.containerIdentifier("sheet.billPay")
	}

	private var facts: some View {
		GroupedRows {
			LabeledRow(BillWords.paidOn(isIncome: card.receives)) {
				DatePicker(BillWords.paidOn(isIncome: card.receives), selection: $pay.date, displayedComponents: .date)
					.veritasDatePicker()
					.labelsHidden()
					.accessibilityIdentifier("\(id).date")
			}
			divider
			LabeledRow("Amount") { amount(pay.amount, focus: !asksForStatement, id: "\(id).amount") }
			if let short = pay.preview?.short {
				divider
				LabeledRow(BillWords.theOther(model.format.amount(short))) {
					BillRestPicker(rest: $pay.rest, isIncome: card.receives, title: BillWords.theOther(model.format.amount(short)), identifier: "\(id).rest")
				}
			}
		}
	}

	/// Escrow is what the person has to look up, so it's where they start typing.
	private var asksForStatement: Bool {
		switch card.wait {
		case .amount?, .firstPayment?: true
		default: false
		}
	}

	private func section(_ section: BillPayModel.Section) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			Text(title(section))
				.font(.text(.heading, weight: .semibold))
				.accessibilityAddTraits(.isHeader)
			GroupedRows {
				if section.loanAccountID != nil, pay.showsShares {
					LabeledRow(BillWords.itsShare) {
						HStack(spacing: Spacing.s3) {
							if let share = section.share {
								amount(share, id: "\(id).share.\(section.id)", label: "\(title(section)), \(BillWords.itsShare)")
							} else {
								figure(section.total, before: section.takesRest ? BillWords.theRest : nil)
							}
							Color.clear.frame(width: Self.envelopeWidth, height: 0)
						}
					}
					divider
				}
				ForEach(section.lines) { line in
					if line.id != section.lines.first?.id { divider }
					row(line, in: section)
				}
			}
			if let warning = pay.warning(for: section) {
				WarningLine(warning)
					.accessibilityIdentifier("\(id).warning.\(section.id)")
					.revealsInDialog("\(id).warning.\(section.id)")
			}
		}
		.containerIdentifier("\(id).section.\(section.id)")
	}

	private func title(_ section: BillPayModel.Section) -> String {
		guard let loan = section.loanAccountID else { return BillWords.split }
		return pay.showsShares ? pay.names.account(loan) ?? BillWords.howMuchIsInterest : BillWords.howMuchIsInterest
	}

	private func row(_ line: BillPayModel.Line, in section: BillPayModel.Section) -> some View {
		HStack(spacing: Spacing.s3) {
			VStack(alignment: .leading, spacing: Spacing.s0) {
				Text(name(line))
				if let note = note(line) { caption(note) }
			}
			.layoutPriority(1)
			Spacer(minLength: Spacing.s2)
			if let field = line.field {
				if pay.isEstimate(line) { quiet(BillWords.about) }
				amount(field, focus: asksForStatement && line.id == statementLine, id: "\(id).line.\(line.id)", label: name(line))
			} else if line.isPrincipal {
				figure(pay.isWaiting(section) ? nil : line.value.amount, before: nil)
			} else {
				figure(line.value.amount, before: BillWords.theRest)
			}
			if section.loanAccountID != nil {
				EnvelopeMenu(groups: envelopes, selection: Binding(get: { line.value.categoryId }, set: { pay.choose(envelope: $0, for: line) }), limit: Self.envelopeWidth, none: EnvelopeWords.choose)
					.frame(width: Self.envelopeWidth, alignment: .trailing)
					.accessibilityIdentifier("\(id).envelope.\(line.id)")
			}
		}
		.padding(.horizontal, Spacing.s4)
		.padding(.vertical, Spacing.s1)
		.frame(minHeight: Size.row)
		.accessibilityElement(children: .contain)
	}

	private static let envelopeWidth: CGFloat = 176
	private static let amountWidth: CGFloat = 120
	/// Ends a figure that isn't typed where an amount field's digits end.
	static let figureInset = Spacing.s1

	private var statementLine: Int? { pay.lines.first { $0.value.part == .escrow }?.id }

	/// Money going out never comes from an income envelope.
	private var envelopes: [EnvelopeGroup] {
		pay.names.categoryGroups.filter { !$0.hidden && !$0.isIncome }
	}

	private func name(_ line: BillPayModel.Line) -> String {
		if line.value.loanAccountId != nil { return BillWords.part(line.value.part) }
		let payee = pay.names.payees.first { $0.id == line.value.payeeId }
		if let payee, payee.transferAccountId != nil { return PayeeText(payee: payee.name, amount: line.value.amount, isTransfer: true).label }
		return pay.names.category(line.value.categoryId) ?? line.value.notes ?? EnvelopeWords.uncategorized
	}

	private func note(_ line: BillPayModel.Line) -> String? {
		guard line.value.part == .escrow else { return nil }
		if pay.needsStatement(line) { return BillWords.firstEscrow }
		if case .amount(let last)? = card.wait { return BillWords.lastEscrow(whenPaid: model.format.amount(last)) }
		return nil
	}

	private func amount(_ field: AmountFieldModel, focus: Bool = false, id: String, label: String? = nil) -> some View {
		AmountTextField(field: field, takesFocus: focus, label: label)
		.frame(width: Self.amountWidth)
		.accessibilityIdentifier(id)
	}

	private func figure(_ amount: Int64?, before word: String?) -> some View {
		HStack(alignment: .firstTextBaseline, spacing: Spacing.s2) {
			if let word { quiet(word) }
			Text(amount.map { model.format.amount(card.receives ? $0 : -$0) } ?? "")
				.font(.figures(.body, weight: .semibold))
				.padding(.trailing, Self.figureInset)
		}
		.fixedSize()
		.frame(minWidth: Self.amountWidth, alignment: .trailing)
		.accessibilityElement(children: .combine)
	}

	private func quiet(_ text: String) -> some View { Text(text).foregroundStyle(.textSecondary) }

	private func caption(_ text: String) -> some View {
		Text(text)
			.font(.text(.caption))
			.foregroundStyle(.textSecondary)
			.fixedSize(horizontal: false, vertical: true)
	}

	private var divider: some View { Divider().padding(.leading, Spacing.s4) }

	private var problem: String? { pay.amount.problem ?? model.problem(for: card.billId) ?? pay.linesProblem }

	private func markPaid(_ button: String, isNamed: Bool = true, usingNewInterest: Bool = false) {
		$press.save(button, isNamed: isNamed && pay.countedTwice.isEmpty, lines: { pay.linesToRead }, why: { problem }) {
			await model.payOfferingUndo(pay, having: $0, usingNewInterest: usingNewInterest, toasts: toasts)
		} then: { _ in dismiss() }
	}
}
