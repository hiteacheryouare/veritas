import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Move money (R-XFER-1, design/mockups/move-money.html). Editing a
/// transfer opens it too, since either side edits the pair (R-XFER-3).
struct MoveMoneySheet: View {
	@State private var model: MoveMoneyModel
	@State private var isConfirmingPurpose = false
	@State private var showsMore = false
	@State private var press = SavePress()
	@Environment(\.dismissTakeover) private var dismiss
	@Environment(\.identities) private var identities

	init(model: MoveMoneyModel) {
		_model = State(initialValue: model)
	}

	init(workspace: WorkspaceModel, fromID: String) {
		self.init(model: MoveMoneyModel(workspace: workspace, fromID: fromID))
	}

	var body: some View {
		TakeoverDialog(model.splitting.map { words.splitTitle($0.date) } ?? "Move money") {
			content
		} footer: {
			Button("Cancel", role: .cancel) { dismiss() }
				.buttonStyle(.secondary)
			if let ours = model.interestToUse {
				let keep = words.keep(model.previewedInterest), use = words.use(ours)
				SaveButton(keep, press: press) { save(keep, isNamed: false) { await model.save(having: $0) } }
					.buttonStyle(.secondary)
					.disabled(!model.canSave && !model.linesToRead.asksForMissing)
					.accessibilityIdentifier("moveMoney.keepTyped")
				SaveButton(use, press: press) { save(use, isNamed: false) { await model.saveUsingOurInterest(having: $0) } }
					.buttonStyle(.primary)
					.keyboardShortcut(.defaultAction)
					.disabled(!model.canUseOurInterest && !model.linesToRead.asksForMissing)
					.accessibilityIdentifier("moveMoney.useOurs")
			} else {
				SaveButton(saveTitle, press: press) {
					if model.canSave, model.asksPurpose, model.purpose.confirmation != nil {
						if !NSEvent.isRepeatClick(NSApp.currentEvent), !press.isBusy { isConfirmingPurpose = true }
					} else {
						save(saveTitle) { await model.save(having: $0) }
					}
				}
				.buttonStyle(.primary)
				.keyboardShortcut(.defaultAction)
				.disabled(!model.canSave && !model.linesToRead.asksForMissing)
				.accessibilityIdentifier("moveMoney.save")
			}
		}
		.purposeConfirmation(model.purpose.confirmation, isPresented: $isConfirmingPurpose) {
			save(saveTitle) { await model.save(having: $0) }
		}
		.readsBeforeSaving(model.linesToRead, $press)
		.task { await model.load() }
		.task(id: model.previewKey) { await model.refreshPreview() }
		.tracksUnsavedEdits([
			model.fromID, model.toID, model.amount.text, model.date, model.notes, model.interest.text, model.escrow.text,
			model.fees.text, model.interestCategoryID, model.principalCategoryID, model.escrowCategoryID, model.feesCategoryID,
		])
		.containerIdentifier("sheet.moveMoney")
	}

	private var words: InterestWords { model.words }

	private var saveTitle: String { model.splitting != nil ? InterestWords.splitPayment : model.isNew ? "Move Money" : "Save" }

	private func save(_ button: String, isNamed: Bool = true, by write: @escaping @MainActor (LinesToRead) async -> Bool) {
		$press.save(button, isNamed: isNamed && model.interestToUse == nil, lines: { model.linesToRead }, why: { model.problem }, by: write) { _ in dismiss() }
	}

	private var content: some View {
		@Bindable var model = model
		return VStack(alignment: .leading, spacing: Spacing.s4) {
			HStack(alignment: .top, spacing: Spacing.s3) {
				end("From", selection: $model.fromID, balance: model.preview?.from, id: "moveMoney.from")
				Text("→")
					.font(.text(.title, weight: .semibold))
					.foregroundStyle(.textSecondary)
					.padding(.top, 26)
					.accessibilityHidden(true)
				end("To", selection: Binding(get: { model.toID ?? "" }, set: { model.toID = $0.isEmpty ? nil : $0 }), balance: model.preview?.to, id: "moveMoney.to")
			}
			.disabled(model.splitting != nil)
			GroupedRows {
				LabeledRow("Amount") {
					AmountTextField(field: model.amount, takesFocus: model.isNew)
						.frame(width: 140)
						.accessibilityIdentifier("moveMoney.amount")
				}
				if let problem = model.amount.problem {
					ProblemNote(text: problem)
						.padding(.horizontal, Spacing.s4)
						.padding(.bottom, Spacing.s2)
				}
				Divider()
				LabeledRow("Date") {
					DatePicker("Date", selection: $model.date, displayedComponents: .date)
						.veritasDatePicker()
						.labelsHidden()
						.accessibilityIdentifier("moveMoney.date")
				}
			}
			MoreOptions(identifier: "moveMoney.more", isExpanded: $showsMore) {
				GroupedRows {
					LabeledRow("Notes") {
						TagNotesField(text: $model.notes, prompt: "", completion: model.tags, identifier: "moveMoney.notes")
							.frame(width: 300)
					}
				}
			}
			if model.isLoanPayment && model.dividesPayment {
				LoanSplit(model: model)
			} else if model.asksPurpose {
				TransferPurposeSection(purpose: model.purpose)
			}
			if let problem = model.problem, model.amount.problem == nil {
				ProblemNote(text: problem)
					.revealsInDialog("moveMoney.problem")
			}
		}
	}

	private func end(_ title: String, selection: Binding<String>, balance: BalanceAfter?, id: String) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			Text(title)
				.font(.text(.caption, weight: .semibold))
				.foregroundStyle(.textSecondary)
			Picker(title, selection: selection) {
				if selection.wrappedValue.isEmpty {
					Text("Choose an account").tag("")
				}
				ForEach(model.accounts) { account in
					AccountMenuLabel(name: "\(account.name)  \(model.format.currency(account.total))", shown: identities.shown(forAccount: account.id, name: account.name), account: account.id).tag(account.id)
				}
			}
			.labelsHidden()
			.accessibilityIdentifier(id)
			if let balance {
				Grid(alignment: .leading, horizontalSpacing: Spacing.s3, verticalSpacing: Spacing.s0) {
					GridRow {
						Text("Now")
						Text(model.format.currency(balance.now)).font(.figures(.body))
					}
					if model.showsAfter {
						GridRow {
							Text("After")
							Text(model.format.currency(balance.after))
								.font(.figures(.body, weight: .semibold))
								.foregroundStyle(.textPrimary)
								.accessibilityIdentifier("\(id).after")
						}
					}
				}
				.foregroundStyle(.textSecondary)
				.padding(.horizontal, Spacing.s3)
				.padding(.vertical, Spacing.s2)
				.frame(maxWidth: .infinity, alignment: .leading)
				.background(.surfaceHover, in: .rect(cornerRadius: Radius.control))
				// The group's label isn't rebuilt when the After row is inserted, so
				// the After figure is also its own element that appears with the row.
				.accessibilityElement(children: .contain)
				.accessibilityLabel(balanceLabel(balance))
				.accessibilityIdentifier("\(id).balance")
			}
		}
		.frame(maxWidth: .infinity, alignment: .leading)
	}

	func balanceLabel(_ balance: BalanceAfter) -> String {
		let now = "Now \(model.format.currency(balance.now))"
		guard model.showsAfter else { return now }
		return "\(now), After \(model.format.currency(balance.after))"
	}
}

/// R-DEBT-2: the payment's interest is typed, and principal is what's left.
private struct LoanSplit: View {
	@Bindable var model: MoveMoneyModel

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			Text("How much is principal, and how much is interest?")
				.font(.text(.heading, weight: .semibold))
			Explainer("Interest is what the lender charges, and principal is the part that lowers what you owe.")
			GroupedRows {
				VStack(alignment: .leading, spacing: Spacing.s1) {
					HStack(spacing: Spacing.s3) {
						Text("Interest")
						Spacer()
						if model.interestIsEstimate {
							Text(InterestWords.about)
								.foregroundStyle(.textSecondary)
								.accessibilityIdentifier("moveMoney.about")
						}
						AmountTextField(field: model.interest, takesFocus: false, label: "Interest")
							.frame(width: 120)
							.accessibilityIdentifier("moveMoney.interest")
						EnvelopeMenu(groups: model.envelopes, selection: $model.interestCategoryID, none: EnvelopeWords.choose)
							.accessibilityIdentifier("moveMoney.interestEnvelope")
					}
					if let blank {
						Text(blank)
							.font(.text(.caption))
							.foregroundStyle(.textSecondary)
							.fixedSize(horizontal: false, vertical: true)
							.accessibilityIdentifier("moveMoney.blank")
					}
				}
				.padding(.horizontal, Spacing.s4)
				.padding(.vertical, Spacing.s2)
				.frame(minHeight: Size.row)
				Divider()
				HStack(spacing: Spacing.s3) {
					Text("Principal")
					Spacer()
					Text(model.loan.map { model.format.amount($0.principal) } ?? "")
						.font(.figures(.body))
						.foregroundStyle(.textSecondary)
						.padding(.trailing, Spacing.s1)
						.frame(width: 120, alignment: .trailing)
						.accessibilityIdentifier("moveMoney.principal")
					EnvelopeMenu(groups: model.envelopes, selection: $model.principalCategoryID, none: EnvelopeWords.choose)
						.accessibilityIdentifier("moveMoney.principalEnvelope")
				}
				.padding(.horizontal, Spacing.s4)
				.frame(minHeight: Size.row)
				if model.showsEscrowAndFees {
					Divider()
					part("Escrow", field: model.escrow, envelope: $model.escrowCategoryID, id: "moveMoney.escrow")
					Divider()
					part("Fees", field: model.fees, envelope: $model.feesCategoryID, id: "moveMoney.fees")
				}
			}
			if !model.showsEscrowAndFees {
				Button("Add Escrow or Fees") { model.showsEscrowAndFees = true }
					.buttonStyle(.accentLink)
					.accessibilityIdentifier("moveMoney.showEscrow")
			}
			if let question = model.loan?.asks {
				LoanSidePicker(question: question, answers: $model.loanSides, format: model.format)
			}
			if let twice = model.countedTwice {
				WarningLine(model.words.countedTwice(twice, of: model.previewedInterest))
					.accessibilityIdentifier("moveMoney.countedTwice")
					.revealsInDialog("moveMoney.countedTwice")
			}
			if let loan = model.loan {
				switch loan.problem {
				case .paymentTooSmall(let shortBy)?:
					ProblemNote(text: model.loanProblem(.paymentTooSmall(shortBy: shortBy)))
						.accessibilityIdentifier("moveMoney.loanProblem")
						.revealsInDialog("moveMoney.loanProblem")
				case .paysOff(let credit)?:
					Text(model.loanProblem(.paysOff(credit: credit)))
						.accessibilityIdentifier("moveMoney.loanProblem")
						.revealsInDialog("moveMoney.loanProblem")
				case nil:
					if let estimate = loan.estimate, let rate = loan.rateE8 {
						Text("About \(model.format.currency(estimate)) is probably interest at \(interestRateText(rateE8: rate, style: model.numberStyle))% a year.")
							.font(.text(.caption))
							.foregroundStyle(.textSecondary)
							.accessibilityIdentifier("moveMoney.estimate")
					}
				}
			}
		}
		.containerIdentifier("moveMoney.loan")
	}

	/// Why the interest was left empty.
	private var blank: String? {
		guard model.interest.text.isEmpty else { return nil }
		return switch model.loan?.due?.blank {
		case .added?: InterestWords.typeWhatWentToInterest
		case .laterPayment(let date)?: model.words.laterPayment(date)
		case nil: nil
		}
	}

	private func part(_ title: String, field: AmountFieldModel, envelope: Binding<String?>, id: String) -> some View {
		HStack(spacing: Spacing.s3) {
			Text(title)
			Spacer()
			AmountTextField(field: field, takesFocus: false, label: title)
				.frame(width: 120)
				.accessibilityIdentifier(id)
			EnvelopeMenu(groups: model.envelopes, selection: envelope, none: EnvelopeWords.choose)
				.accessibilityIdentifier("\(id)Envelope")
		}
		.padding(.horizontal, Spacing.s4)
		.frame(minHeight: Size.row)
	}
}

/// R-XFER-4's question, and LN-17's for money coming in, shared by Move money, the transaction sheet and Mark as Move Money.
struct TransferPurposeSection: View {
	@Bindable var purpose: TransferPurposeModel

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			Text(purpose.title)
				.font(.text(.heading, weight: .semibold))
			Picker(purpose.title, selection: $purpose.answer) {
				ForEach(TransferPurposeModel.Answer.allCases, id: \.self) { answer in
					Text(answer.title(incoming: purpose.incoming)).tag(TransferPurposeModel.Answer?.some(answer))
				}
			}
			.pickerStyle(.radioGroup)
			.labelsHidden()
			.accessibilityIdentifier("purpose.answer")
			if purpose.answer != nil {
				GroupedRows { PurposeEnvelopeRows(purpose: purpose, title: "Envelope") }
				if let caption = purpose.borrowedCaption {
					Text(caption)
						.font(.text(.caption))
						.foregroundStyle(.textSecondary)
						.accessibilityIdentifier("purpose.borrowed")
				}
				PurposeReclassifies(purpose: purpose)
			}
			if let warning = purpose.leavesWarning {
				WarningLine(warning)
					.accessibilityIdentifier("purpose.leaves")
					.revealsInDialog("purpose.leaves")
			}
		}
		.containerIdentifier("purpose")
	}
}

/// How many earlier transactions change meaning with the envelope (CLS-3.3).
struct PurposeReclassifies: View {
	let purpose: TransferPurposeModel

	var body: some View {
		if let count = purpose.reclassifies, count > 0, let id = purpose.categoryID, let name = purpose.name(of: id) {
			Text("\(count) earlier \(count == 1 ? "transaction" : "transactions") in \(name) will count as \(purpose.answer == .saving ? "savings" : "debt paydown").")
				.font(.text(.caption))
				.foregroundStyle(.textSecondary)
				.accessibilityIdentifier("purpose.reclassifies")
		}
	}
}

/// The answer's envelope, and a new one's name.
struct PurposeEnvelopeRows: View {
	@Bindable var purpose: TransferPurposeModel
	let title: String

	var body: some View {
		LabeledRow(title) { envelope }
		if purpose.createsEnvelope {
			Divider()
			LabeledRow("Name") {
				TextField("Name", text: $purpose.newEnvelopeName)
					.labelsHidden()
					.multilineTextAlignment(.trailing)
					.textFieldStyle(.plain)
					.frame(width: 220)
					.accessibilityIdentifier("purpose.newName")
			}
		}
	}

	@ViewBuilder private var envelope: some View {
		if let fixed = purpose.fixedEnvelope {
			Text(fixed.name)
				.foregroundStyle(.textSecondary)
				.accessibilityIdentifier("purpose.envelope")
		} else {
			Picker(title, selection: Binding(
				get: { purpose.createsEnvelope ? "new" : purpose.categoryID ?? "" },
				set: { choice in
					if choice == "new" {
						Task { await purpose.chooseNewEnvelope() }
					} else {
						Task { await purpose.choose(choice.isEmpty ? nil : choice) }
					}
				}
			)) {
				Text(EnvelopeWords.choose).tag("")
				ForEach(purpose.revivals, id: \.categoryId) { match in
					Text(TransferPurposeModel.label(match)).tag(match.categoryId)
				}
				ForEach(groups, id: \.self) { group in
					Section(group) {
						ForEach(purpose.choices.filter { $0.group == group }) { Text($0.name).tag($0.id) }
					}
				}
				if purpose.canCreateEnvelope {
					Divider()
					Text("New envelope").tag("new")
				}
			}
			.formPicker(upTo: 220)
			.help(purpose.choices.first { $0.id == purpose.categoryID }?.name ?? "")
			.accessibilityIdentifier("purpose.envelope")
		}
	}

	private var groups: [String] {
		purpose.choices.reduce(into: []) { names, choice in
			if names.last != choice.group { names.append(choice.group) }
		}
	}
}

extension View {
	/// CLS-4.1: a hidden or archived envelope is shown again, or a new
	/// envelope's hidden group is, only once the user agrees. Cancel writes nothing.
	func purposeConfirmation(_ confirmation: TransferPurposeModel.Confirmation?, isPresented: Binding<Bool>, confirm: @escaping () -> Void) -> some View {
		takeoverConfirm(confirmation?.title ?? "", isPresented: isPresented, message: confirmation?.message) {
			ConfirmButton(confirmation?.action ?? "OK", action: confirm)
		}
	}
}
