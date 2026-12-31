import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// What an envelope counts as, asked from a card's line (RC-4.1). Nothing is
/// chosen for the person, and an open goal's envelope says why it can't change.
struct KindFixSheet: View {
	let model: KindFixModel
	let desk: CardDesk
	@Environment(\.dismissTakeover) private var dismiss

	var body: some View {
		TakeoverDialog(model.sorting.map { ReportCardWords.fixTitle($0.name) } ?? ReportCardWords.noEnvelopeTitle) {
			Group {
				if let sorting = model.sorting, let subject = model.subject {
					question(sorting, subject)
				} else if let failure = model.failure {
					LoadFailureView(failure: failure, place: .card, identifier: "kindFix.failure") { await model.load() }
				} else {
					ScreenState(kind: .loading).frame(minHeight: 160)
				}
			}
			.motion(.fast, value: model.index)
		} footer: {
			if model.subjects.count > 1 {
				Text(ReportCardWords.step(model.index + 1, of: model.subjects.count))
					.font(.text(.body))
					.foregroundStyle(.textSecondary)
					.accessibilityIdentifier("kindFix.step")
				Spacer()
			}
			if model.isLast {
				Button(ReportCardWords.cancel, role: .cancel) { dismiss() }
					.buttonStyle(.secondary)
			} else {
				Button(ReportCardWords.skip) { if !NSEvent.isRepeatClick() { model.advance() } }
					.buttonStyle(.secondary)
					.accessibilityIdentifier("kindFix.skip")
			}
			if let payments = model.subject?.payments, let sorting = model.sorting, sorting.openGoal {
				Button(ReportCardWords.fileUnderAnother) {
					dismiss()
					desk.filePayments(payments)
				}
				.buttonStyle(.primary)
				.keyboardShortcut(.defaultAction)
				.accessibilityIdentifier("kindFix.another")
			} else {
				Button(model.isLast ? ReportCardWords.save : ReportCardWords.saveAndContinue) {
					guard !NSEvent.isRepeatClick() else { return }
					Task { if await model.save() { dismiss() } }
				}
				.buttonStyle(.primary)
				.keyboardShortcut(.defaultAction)
				.disabled(!model.canSave)
				.accessibilityIdentifier("kindFix.save")
			}
		}
		.task(id: model.index) { await model.load() }
		.containerIdentifier("sheet.kindFix")
	}

	@ViewBuilder private func question(_ sorting: EnvelopeSorting, _ subject: KindFixModel.Subject) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s4) {
			Text(ReportCardWords.fixAmount(subject.amount, dates: model.dates, format: model.format))
				.foregroundStyle(.textSecondary)
				.fixedSize(horizontal: false, vertical: true)
			if sorting.openGoal {
				Text(ReportCardWords.openGoal(sorting.name))
					.fixedSize(horizontal: false, vertical: true)
					.accessibilityIdentifier("kindFix.openGoal")
			} else {
				GroupedRows {
					ForEach(Array(model.choices.enumerated()), id: \.element) { index, kind in
						if index > 0 { Divider().overlay(Color.separator) }
						KindChoiceRow(kind: kind, isChosen: model.choice == kind) { Task { await model.choose(kind) } }
					}
				}
				.accessibilityElement(children: .contain)
				if let count = model.reclassifies {
					VStack(alignment: .leading, spacing: Spacing.s2) {
						Text(ReportCardWords.reclassifies(count))
							.accessibilityIdentifier("kindFix.reclassifies")
						if model.choice == .debtPrincipal, sorting.purchases > 0 {
							Text(ReportCardWords.purchases(sorting.purchases))
								.accessibilityIdentifier("kindFix.purchases")
						}
					}
					.foregroundStyle(.textSecondary)
					.fixedSize(horizontal: false, vertical: true)
				}
			}
			if let problem = model.problem { ProblemNote(text: problem) }
		}
		.font(.text(.body))
	}
}

private struct KindChoiceRow: View {
	let kind: CategoryKind
	let isChosen: Bool
	let choose: () -> Void
	@State private var isHovering = false

	var body: some View {
		let words = ReportCardWords.kind(kind)
		Button(action: choose) {
			HStack(alignment: .firstTextBaseline, spacing: Spacing.s3) {
				Image(systemName: isChosen ? "largecircle.fill.circle" : "circle")
					.foregroundStyle(isChosen ? Color.accent : Color.textTertiary)
					.accessibilityHidden(true)
				VStack(alignment: .leading, spacing: Spacing.s0) {
					Text(words.title).font(.text(.body, weight: .medium))
					Text(words.detail)
						.foregroundStyle(.textSecondary)
						.fixedSize(horizontal: false, vertical: true)
				}
				Spacer(minLength: 0)
			}
			.padding(.horizontal, Spacing.s4)
			.padding(.vertical, Spacing.s3)
			.background(isHovering ? Color.surfaceHover : .clear)
			.contentShape(.rect)
		}
		.buttonStyle(.plain)
		.onHover { isHovering = $0 }
		.accessibilityAddTraits(isChosen ? .isSelected : [])
		.accessibilityIdentifier("kindFix.kind.\(kind)")
	}
}

/// What each payment with no envelope was for, one at a time (RC-4.2).
struct PaymentFixSheet: View {
	let model: PaymentFixModel
	let desk: CardDesk
	@State private var isConfirming = false
	@State private var press = SavePress()
	@Environment(\.dismissTakeover) private var dismiss

	var body: some View {
		TakeoverDialog(ReportCardWords.paymentTitle(model.payment?.payee)) {
			Group {
				if let payment = model.payment {
					question(payment)
				} else if let failure = model.failure {
					LoadFailureView(failure: failure, place: .card, identifier: "paymentFix.failure") { await model.load() }
				} else if model.payments != nil {
					Text(ReportCardWords.nothingLeft).foregroundStyle(.textSecondary)
				} else {
					ScreenState(kind: .loading).frame(minHeight: 160)
				}
			}
			.motion(.fast, value: model.index)
		} footer: {
			if let count = model.payments?.count, count > 1 {
				Text(ReportCardWords.step(model.index + 1, of: count))
					.font(.text(.body))
					.foregroundStyle(.textSecondary)
					.accessibilityIdentifier("paymentFix.step")
				Spacer()
			}
			if model.isLast {
				Button(ReportCardWords.cancel, role: .cancel) { dismiss() }
					.buttonStyle(.secondary)
			} else {
				Button(ReportCardWords.skip) { if !NSEvent.isRepeatClick(), press.mayLeave() { Task { await model.advance() } } }
					.buttonStyle(.secondary)
					.accessibilityIdentifier("paymentFix.skip")
			}
			if model.needsTransaction {
				Button(ReportCardWords.openTransaction) {
					let editor = model.editor()
					dismiss()
					desk.transaction = editor
				}
				.buttonStyle(.primary)
				.keyboardShortcut(.defaultAction)
				.disabled(model.row == nil)
				.accessibilityIdentifier("paymentFix.open")
			} else {
				SaveButton(saveTitle, press: press) {
					guard !NSEvent.isRepeatClick(), !press.isBusy else { return }
					if model.purpose.confirmation != nil { isConfirming = true } else { save() }
				}
				.buttonStyle(.primary)
				.keyboardShortcut(.defaultAction)
				.disabled(!model.canSave)
				.accessibilityIdentifier("paymentFix.save")
			}
		}
		.purposeConfirmation(model.purpose.confirmation, isPresented: $isConfirming) { save() }
		.readsBeforeSaving(model.purpose.linesToRead, $press)
		.task { await model.load() }
		.containerIdentifier("sheet.paymentFix")
	}

	private var saveTitle: String { model.isLast ? ReportCardWords.save : ReportCardWords.saveAndContinue }

	private func save() {
		let index = model.index
		$press.save(saveTitle, lines: { model.purpose.linesToRead }, why: { model.index == index ? model.problem : "" }, by: { await model.save(having: $0) }) { _ in dismiss() }
	}

	private func question(_ payment: ReportTransaction) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s4) {
			Text(ReportCardWords.paymentLine(payment.amount, date: payment.date, account: payment.accountName, format: model.format))
				.foregroundStyle(.textSecondary)
				.fixedSize(horizontal: false, vertical: true)
			if let reason = model.reason {
				Text(reason).fixedSize(horizontal: false, vertical: true)
			}
			if model.row == nil, let failure = model.failure {
				LoadFailureView(failure: failure, place: .card, identifier: "paymentFix.failure") { await model.load() }
			} else if model.needsTransaction {
				Text(model.isSplitLine ? ReportCardWords.splitLine : ReportCardWords.betweenBudgetAccounts).fixedSize(horizontal: false, vertical: true)
			} else if model.row != nil {
				TransferPurposeSection(purpose: model.purpose)
			} else {
				ScreenState(kind: .loading).frame(minHeight: 100)
			}
			if let problem = model.problem {
				ProblemNote(text: problem)
					.revealsInDialog("paymentFix.problem")
			}
		}
		.font(.text(.body))
	}
}
