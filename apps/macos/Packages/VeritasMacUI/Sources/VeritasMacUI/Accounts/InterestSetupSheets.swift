import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// "Don't Know the Rate?", under a rate that isn't typed yet.
private struct UnknownRateLink: View {
	let action: () -> Void

	var body: some View {
		Button(InterestWords.dontKnowTheRate, action: action)
			.buttonStyle(.accentLink)
			.font(.text(.caption))
			.padding(.horizontal, Spacing.s4)
			.accessibilityIdentifier("interest.dontKnow")
	}
}

/// A savings account's rate and which kind it is, on its own sheet and in New Account.
struct SavingsRateRow: View {
	@Binding var rateText: String
	@Binding var basis: InterestBasis
	let caption: String?
	@FocusState.Binding var isFocused: Bool

	var body: some View {
		CaptionedRow(InterestWords.rate, caption: caption) {
			HStack(spacing: Spacing.s2) {
				RateField(title: InterestWords.rate, text: $rateText, identifier: "savings.rate", isFocused: $isFocused)
				Picker(InterestWords.interestRate, selection: $basis) {
					ForEach([InterestBasis.apy, .interestRate], id: \.self) { Text(InterestWords.basis($0)).tag($0) }
				}
				.formPicker()
				.accessibilityIdentifier("savings.basis")
			}
		}
	}
}

/// Interest on a savings account (design/layouts.md §23): the rate and what we do on interest
/// day, with what we assumed under More Options.
struct SavingsInterestSheet: View {
	@Bindable var model: SavingsInterestModel
	let findRate: () -> Void
	@State private var showsMore = false
	@FocusState private var isRateFocused: Bool
	@Environment(\.dismissTakeover) private var dismiss

	var body: some View {
		TakeoverDialog(InterestWords.savingsTitle(model.accountName)) {
			VStack(alignment: .leading, spacing: Spacing.s4) {
				if model.hasRate {
					GroupedRows {
						LabeledRow(InterestWords.keepTrack) {
							Toggle(InterestWords.keepTrack, isOn: $model.isOn)
								.toggleStyle(.switch).veritasToggle()
								.labelsHidden()
								.accessibilityIdentifier("savings.isOn")
						}
					}
				}
				Group {
					VStack(alignment: .leading, spacing: Spacing.s2) {
						face
						if model.canFindRate, model.basis == .apy, model.rateText.isEmpty { UnknownRateLink(action: findRate) }
					}
					MoreOptions(identifier: "savings.more", isExpanded: $showsMore) { assumed }
				}
				.disabled(!model.isOn)
				.foregroundStyle(model.isOn ? Color.textPrimary : Color.textTertiary)
				if let problem = model.problem {
					ProblemNote(text: problem)
						.accessibilityIdentifier("savings.problem")
				}
			}
		} footer: {
			Button("Cancel", role: .cancel) { dismiss() }
				.buttonStyle(.secondary)
			Button(model.hasRate ? "Save" : InterestWords.turnOn) {
				guard !NSEvent.isRepeatClick() else { return }
				Task { if await model.save() { dismiss() } }
			}
			.buttonStyle(.primary)
			.keyboardShortcut(.defaultAction)
			.disabled(model.isSaving || model.needsEnvelope || (!model.hasRate && model.rateText.isEmpty))
			.accessibilityIdentifier("savings.save")
		}
		.task { await model.load() }
		.onChange(of: model.needsEnvelope, initial: true) { if model.needsEnvelope { showsMore = true } }
		.focusOnAppear($isRateFocused, when: !model.hasRate)
		.tracksUnsavedEdits([model.isOn, model.rateText, model.basis, model.compounds, model.posting, model.arrives, model.lastArrived, model.categoryID])
		.containerIdentifier("sheet.savingsInterest")
	}

	private var face: some View {
		GroupedRows {
			if !model.hasRate {
				SavingsRateRow(rateText: $model.rateText, basis: $model.basis, caption: model.apyCaption, isFocused: $isRateFocused)
				Divider()
				if model.basis == .interestRate {
					LabeledRow(InterestWords.compounds) {
						Picker(InterestWords.compounds, selection: $model.compounds) {
							ForEach([InterestCompounds.everyDay, .whenPaid], id: \.self) { Text(InterestWords.compounds($0)).tag($0) }
						}
						.formPicker()
						.accessibilityIdentifier("savings.compounds")
					}
					Divider()
				}
			}
			LabeledRow(InterestWords.onInterestDay) {
				Picker(InterestWords.onInterestDay, selection: $model.posting) {
					ForEach([InterestPosting.askMe, .addIt], id: \.self) { Text(InterestWords.posting($0)).tag($0) }
				}
				.segmentedChoice()
				.accessibilityIdentifier("savings.posting")
			}
		}
		.motion(.settle, value: model.basis)
	}

	private var assumed: some View {
		GroupedRows {
			LabeledRow(InterestWords.arrives) {
				Picker(InterestWords.arrives, selection: $model.arrives) {
					ForEach([InterestArrives.everyMonth, .everyThreeMonths], id: \.self) { Text(InterestWords.every($0)).tag($0) }
				}
				.formPicker()
				.accessibilityIdentifier("savings.arrives")
			}
			Divider()
			LabeledRow(InterestWords.lastArrived) {
				DatePicker(InterestWords.lastArrived, selection: $model.lastArrived, in: ...model.latest, displayedComponents: .date)
					.veritasDatePicker()
					.labelsHidden()
					.accessibilityIdentifier("savings.lastArrived")
			}
			if model.isOnBudget {
				Divider()
				LabeledRow(InterestWords.goesTo) {
					EnvelopeMenu(groups: model.envelopes, selection: $model.categoryID, limit: 200, none: EnvelopeWords.choose)
						.accessibilityIdentifier("savings.goesTo")
				}
			}
		}
	}
}

/// Loan details: the rate, whether it's being paid, and what we assumed about its interest.
struct LoanDetailsSheet: View {
	@Bindable var model: LoanDetailsModel
	let findRate: () -> Void
	@State private var showsMore = false
	@State private var hasOpened = false
	@State private var press = SavePress()
	@State private var back = OpeningPress()
	@FocusState private var isRateFocused: Bool
	@Environment(\.dismissTakeover) private var dismiss

	private var words: InterestWords { model.words }

	var body: some View {
		TakeoverDialog(InterestWords.loanDetails, onClose: cancel) {
			VStack(alignment: .leading, spacing: Spacing.s4) {
				if model.form != nil {
					VStack(alignment: .leading, spacing: Spacing.s2) {
						face.onAppear {
							hasOpened = true
							press.shown()
						}
						if model.canFindRate, model.showsRate, model.rateText.isEmpty { UnknownRateLink(action: findRate) }
						if let warning = model.rateWarning {
							WarningLine(warning)
								.accessibilityIdentifier("loan.rateWarning")
								.revealsInDialog("loan.rateWarning")
						}
					}
					MoreOptions(identifier: "loan.more", isExpanded: $showsMore) { assumed }
					if let warning = model.unpaidWarning {
						let id = model.unpaidLower == nil ? "loan.unpaidShort" : "loan.unpaidLower"
						WarningLine(warning)
							.accessibilityIdentifier(id)
							.revealsInDialog(id)
					}
					if model.refusal == nil, let note = model.note {
						Text(note)
							.font(.text(.body))
							.foregroundStyle(.textSecondary)
							.fixedSize(horizontal: false, vertical: true)
							.accessibilityIdentifier("loan.note")
							.revealsInDialog("loan.note")
					}
				}
				if let problem {
					ProblemNote(text: problem)
						.accessibilityIdentifier("loan.problem")
						.revealsInDialog("loan.problem")
				}
			}
			.motion(.settle, value: [model.isPaying, model.isBuilding, model.includesInterest, model.rateWarning != nil, model.unpaidWarning != nil, model.lastPaymentProblem != nil])
		} footer: {
			Button("Cancel", role: .cancel, action: cancel)
				.buttonStyle(.secondary)
			Button(model.hasChanges ? InterestWords.reviewChanges : "Save") {
				guard let read = press.lines() else { return }
				Task { await save(having: read) }
			}
			.buttonStyle(.primary)
			.keyboardShortcut(.defaultAction)
			.disabled(model.form == nil || model.isSaving || model.refusal != nil)
			.accessibilityIdentifier("loan.save")
		}
		.readsBeforeSaving(model.linesToRead, $press)
		.task { await model.load() }
		.task(id: model.key) { await model.refreshPreview() }
		.task(id: model.unpaid.text) {
			try? await Task.sleep(for: .milliseconds(500))
			if !Task.isCancelled { await model.settleUnpaid() }
		}
		.onChange(of: [model.rateWarning != nil, model.unpaidLower != nil, model.unpaidShort != nil], initial: true) { old, new in
			let isNew = zip(old, new).map { $1 && (!$0 || old == new) }
			guard isNew.contains(true) else { return }
			if model.unpaidWarning != nil { showsMore = true }
			press.shownAgain()
			// The line under it can be new as well, and its own announcement would cut this one off.
			AccessibilityNotification.Announcement([isNew[0] ? model.rateWarning : nil, model.unpaidWarning, model.note].compactMap(\.self).joined(separator: " ")).post()
		}
		.onChange(of: model.lastPaymentProblem != nil, initial: true) { _, isRefused in
			if isRefused, assumesLastPayment { showsMore = true }
		}
		.takeover(item: $model.review, size: .medium, onDismiss: reopened) { review in
			InterestChangesSheet(review: review) { dismiss() }
		}
		.focusOnAppear($isRateFocused)
		.tracksUnsavedEdits([
			model.rateText, model.isPaying, model.firstPayment, model.payment.text, model.isBuilding, model.startsAgain, model.switchesBill, model.includesInterest, model.checkMonths,
			model.method, model.lastPayment, model.firstDue, model.unpaid.text, model.paymentDay, model.lender, model.notPayingSince, model.charging, model.chargedFrom
		], isReady: model.form != nil)
		.containerIdentifier("sheet.loanDetails")
	}

	private func save(having read: LinesToRead) async {
		let note = model.note, warned = model.unpaidWarning, wasLower = model.unpaidLower != nil, asked = model.rateWarning
		if await model.save(having: read) { return dismiss() }
		press.shownAgain()
		// A warning that has just come up is announced as it does.
		guard model.review == nil, model.rateWarning == nil || model.rateWarning == asked, model.unpaidWarning == nil || warned != nil && wasLower == (model.unpaidLower != nil) else { return }
		let warning = model.unpaidWarning == warned ? nil : model.unpaidWarning
		guard warning != nil || model.note != note else { return }
		let news = [model.problem, warning, model.note].compactMap(\.self).joined(separator: " ")
		if !news.isEmpty { AccessibilityNotification.Announcement(news).post() }
	}

	private func cancel() {
		guard !back.isStillArriving() else { return }
		dismiss()
	}

	/// The press that closed the list of changes mustn't press something here too.
	private func reopened() {
		back.shownAgain()
		press.shownAgain()
	}

	private var face: some View {
		GroupedRows {
			if model.showsRate {
				CaptionedRow(InterestWords.interestRate, caption: InterestWords.notTheApr) {
					RateField(title: InterestWords.interestRate, text: $model.rateText, identifier: "loan.rate", isFocused: $isRateFocused)
				}
				Divider()
			}
			LabeledRow(InterestWords.payingNow) {
				Picker(InterestWords.payingNow, selection: $model.isPaying) {
					Text(InterestWords.yes).tag(true)
					Text(InterestWords.notRightNow).tag(false)
				}
				.segmentedChoice()
				.accessibilityIdentifier("loan.isPaying")
			}
			if model.isPaying { paying } else { notPaying }
			if model.showsBill, let bill = model.form?.bill {
				Divider()
				CaptionedRow(model.isPaying ? InterestWords.resumeBill : InterestWords.pauseBill, caption: words.bill(bill)) {
					Toggle(model.isPaying ? InterestWords.resumeBill : InterestWords.pauseBill, isOn: $model.switchesBill)
						.toggleStyle(.switch).veritasToggle()
						.labelsHidden()
						.accessibilityIdentifier("loan.bill")
				}
			}
			Divider()
			LabeledRow(InterestWords.includesUnpaid) {
				Toggle(InterestWords.includesUnpaid, isOn: $model.includesInterest)
					.toggleStyle(.switch).veritasToggle()
					.labelsHidden()
					.accessibilityIdentifier("loan.includesInterest")
			}
			Divider()
			LabeledRow(InterestWords.checkTheRate) {
				Picker(InterestWords.checkTheRate, selection: $model.checkMonths) {
					ForEach([UInt8?.some(1), 3, 6, 12, nil], id: \.self) { Text(InterestWords.checks($0)).tag($0) }
				}
				.formPicker()
				.accessibilityIdentifier("loan.check")
			}
		}
	}

	@ViewBuilder private var paying: some View {
		if model.isStartingToPay {
			Divider()
			LabeledRow(InterestWords.firstPayment) { date(InterestWords.firstPayment, $model.firstPayment, id: "loan.firstPayment") }
		}
		Divider()
		LabeledRow(InterestWords.payment) { amount(model.payment, id: "loan.payment", takesFocus: !model.showsRate && !hasOpened) }
		if !assumesLastPayment {
			Divider()
			lastPayment
			if model.asksFirstDue {
				Divider()
				LabeledRow(InterestWords.firstDue) {
					date(InterestWords.firstDue, Binding(get: { model.firstDueShown }, set: { model.firstDue = $0 }), id: "loan.firstDue")
				}
			}
		}
	}

	@ViewBuilder private var notPaying: some View {
		Divider()
		CaptionedRow(InterestWords.stillBuilding, caption: InterestWords.stillBuildingCaption) {
			Picker(InterestWords.stillBuilding, selection: $model.isBuilding) {
				Text(InterestWords.yes).tag(true)
				Text(InterestWords.no).tag(false)
			}
			.segmentedChoice()
			.accessibilityIdentifier("loan.isBuilding")
		}
		if !model.isBuilding {
			Divider()
			LabeledRow(InterestWords.startsAgain) {
				DateChoice(title: InterestWords.startsAgain, other: InterestWords.notSureYet, date: $model.startsAgain, start: model.nextMonth, identifier: "loan.startsAgain")
			}
		}
	}

	private var assumed: some View {
		GroupedRows {
			LabeledRow(InterestWords.builds) {
				Picker(InterestWords.builds, selection: $model.method) {
					ForEach(model.methods, id: \.self) { Text(InterestWords.builds($0)).tag($0) }
				}
				.formPicker()
				.accessibilityIdentifier("loan.builds")
			}
			if model.isPaying {
				if assumesLastPayment {
					Divider()
					lastPayment
				}
				if model.asksUnpaid {
					Divider()
					CaptionedRow(InterestWords.unpaidInterest, caption: model.inBalance.map(words.unpaidCaption)) {
						amount(model.unpaid, id: "loan.unpaid", settled: { Task { await model.settleUnpaid() } })
					}
				}
			} else {
				Divider()
				LabeledRow(InterestWords.notPayingSince) { date(InterestWords.notPayingSince, $model.notPayingSince, latest: model.latest, id: "loan.since") }
				Divider()
				LabeledRow(InterestWords.onAddedInterest) { charging }
			}
			Divider()
			LabeledRow(InterestWords.paymentDay) {
				Picker(InterestWords.paymentDay, selection: $model.paymentDay) {
					Text("None").tag(UInt8?.none)
					ForEach(1...31, id: \.self) { day in Text("\(day)").tag(UInt8?.some(UInt8(day))) }
				}
				.formPicker()
				.accessibilityIdentifier("loan.day")
			}
			Divider()
			LabeledRow(InterestWords.lender) {
				TextField(InterestWords.lender, text: $model.lender)
					.labelsHidden()
					.multilineTextAlignment(.trailing)
					.textFieldStyle(.plain)
					.frame(width: 200)
					.accessibilityIdentifier("loan.lender")
			}
		}
	}

	/// Last payment is under More Options, except on a monthly loan with no payment yet.
	private var assumesLastPayment: Bool { model.form?.hasPayment != false || model.method != .monthly }

	/// Why it can't be saved, unless the Last payment row on screen says so.
	private var problem: String? {
		let shown = model.refusal ?? model.problem
		let showsLastPayment = model.isPaying && (showsMore || !assumesLastPayment)
		return showsLastPayment && shown == model.lastPaymentProblem ? nil : shown
	}

	private var lastPayment: some View {
		VStack(alignment: .leading, spacing: 0) {
			LabeledRow(InterestWords.lastPayment) {
				DateChoice(title: InterestWords.lastPayment, other: InterestWords.noneYet, date: $model.lastPayment, start: model.latest, latest: model.latest, identifier: "loan.lastPayment")
			}
			if let problem = model.lastPaymentProblem {
				ProblemNote(text: problem)
					.accessibilityIdentifier("loan.lastPayment.problem")
					.padding(.horizontal, Spacing.s4)
					.padding(.bottom, Spacing.s2)
					.revealsInDialog("loan.lastPayment.problem")
			}
		}
	}

	private var charging: some View {
		HStack(spacing: Spacing.s2) {
			Picker(InterestWords.onAddedInterest, selection: $model.charging) {
				Text(words.charged(.notYet)).tag(LoanDetailsModel.Charging.notYet)
				Text(InterestWords.fromADate).tag(LoanDetailsModel.Charging.from)
				Text(words.charged(.asAdded)).tag(LoanDetailsModel.Charging.asAdded)
			}
			.formPicker()
			.accessibilityIdentifier("loan.charging")
			if model.charging == .from { date(InterestWords.fromADate, $model.chargedFrom, id: "loan.chargedFrom") }
		}
	}

	private func date(_ title: String, _ value: Binding<Date>, latest: Date? = nil, id: String) -> some View {
		DatePicker(title, selection: value, in: Date.distantPast...(latest ?? .distantFuture), displayedComponents: .date)
			.veritasDatePicker()
			.labelsHidden()
			.fixedSize()
			.accessibilityIdentifier(id)
	}

	private func amount(_ field: AmountFieldModel, id: String, takesFocus: Bool = false, settled: @escaping () -> Void = {}) -> some View {
		AmountTextField(field: field, takesFocus: takesFocus) { _ in settled() }
			.frame(width: 120)
			.accessibilityIdentifier(id)
	}
}

/// Find the rate: a balance now, another later, then the rate that fits both and nothing else.
struct FindRateSheet: View {
	@Bindable var model: FindRateModel
	/// Interest on budget needs an envelope first, which the savings sheet asks for.
	let chooseEnvelope: (FoundInterestRate) -> Void
	let showRegister: () -> Void
	@State private var press = SavePress()
	@State private var back = OpeningPress()
	@Environment(\.dismissTakeover) private var dismiss

	private var words: InterestWords { model.words }

	private var title: String {
		guard case .answer = model.step else { return InterestWords.findTitle }
		return model.found == nil ? InterestWords.notFound : InterestWords.about(model.accountName, isLoan: model.isLoan)
	}

	var body: some View {
		TakeoverDialog(title, onClose: close) {
			VStack(alignment: .leading, spacing: Spacing.s4) {
				switch model.step {
				case .first: first
				case .second: second
				case .answer(let answer):
					self.answer(answer)
					if let warning = model.rateWarning {
						WarningLine(warning)
							.accessibilityIdentifier("find.rateWarning")
							.revealsInDialog("find.rateWarning")
					}
					if let adds = model.adds {
						Text(words.usingRateAdds(adds))
							.foregroundStyle(.textSecondary)
							.fixedSize(horizontal: false, vertical: true)
							.accessibilityIdentifier("find.adds")
							.revealsInDialog("find.adds")
					}
				}
				if let problem = model.problem {
					ProblemNote(text: problem)
						.accessibilityIdentifier("find.problem")
						.revealsInDialog("find.problem")
				}
			}
			.font(.text(.body))
		} footer: {
			footer
		}
		.takeover(item: $model.review, size: .medium, onDismiss: reopened) { review in
			InterestChangesSheet(review: review) { dismiss() }
		}
		.readsBeforeSaving(model.linesToRead, $press)
		.onChange(of: model.step) { press.shownAgain() }
		.onChange(of: model.picksSecond) { Task { await model.refreshAdds() } }
		.task(id: model.on) { if model.step == .first { await model.loadAskDate() } }
		.task(id: [model.balance.text, CivilDate.text(model.on)]) { await model.fillInterest() }
		.tracksUnsavedEdits([model.balance.text, model.on, model.askOn, model.interest.text], isReady: model.isReady)
		.containerIdentifier("sheet.findRate")
	}

	@ViewBuilder private var first: some View {
		Text(model.isLoan ? InterestWords.findLoan : InterestWords.findSavings)
			.foregroundStyle(.textSecondary)
			.fixedSize(horizontal: false, vertical: true)
		GroupedRows {
			LabeledRow(InterestWords.balance) { amount(model.balance, focus: true, id: "find.balance") }
			Divider()
			LabeledRow(InterestWords.on) { day(InterestWords.on, $model.on, in: Date.distantPast...model.latest, id: "find.on") }
			Divider()
			LabeledRow(InterestWords.askAgainOn) { day(InterestWords.askAgainOn, $model.askOn, in: model.firstAsk...Date.distantFuture, id: "find.askOn") }
		}
	}

	private var second: some View {
		GroupedRows {
			LabeledRow(InterestWords.balanceNow) { amount(model.balance, focus: true, id: "find.balance") }
			Divider()
			LabeledRow(InterestWords.on) {
				day(InterestWords.on, $model.on, in: min(model.earliest ?? .distantPast, model.latest)...model.latest, id: "find.on")
			}
			if !model.isLoan {
				Divider()
				CaptionedRow(InterestWords.bankPaid, caption: InterestWords.bankPaidCaption) { amount(model.interest, focus: false, id: "find.interest") }
			}
		}
	}

	@ViewBuilder private func answer(_ answer: InterestAnswer) -> some View {
		switch answer {
		case .rate(_, let rate):
			figure(rate)
			if rate.isHigh { WarningLine(InterestWords.unusuallyHigh) }
		case .newer(_, let rate):
			figure(rate)
			Text(InterestWords.newerPayment).fixedSize(horizontal: false, vertical: true)
			if rate.isHigh { WarningLine(InterestWords.unusuallyHigh) }
		case .either(_, let first, let second):
			Picker(title, selection: $model.picksSecond) {
				choice(first).tag(false)
				choice(second).tag(true)
			}
			.pickerStyle(.radioGroup)
			.labelsHidden()
			.accessibilityIdentifier("find.either")
			Text(InterestWords.oneMoreStatement)
				.foregroundStyle(.textSecondary)
		case .lessThanRecorded(let before, let recorded, let after, let missing):
			Text(InterestWords.grewLess)
			GroupedRows {
				LabeledRow(words.balance(on: before.on)) { money(before.balance) }
				Divider()
				LabeledRow(InterestWords.recordedSince) { money(recorded) }
				Divider()
				LabeledRow(words.balance(on: after.on)) { money(after.balance) }
				Divider()
				LabeledRow(InterestWords.missing) { money(missing) }
			}
			.accessibilityIdentifier("find.missing")
		case .noInterest:
			Text(InterestWords.noInterest)
		case .notYet(let since, let after):
			Text(words.notYet(since: since, after: after)).fixedSize(horizontal: false, vertical: true)
		case .overAHundred:
			Text(InterestWords.overTheLimit(isLoan: model.isLoan)).fixedSize(horizontal: false, vertical: true)
		}
	}

	private func figure(_ rate: FoundInterestRate) -> some View {
		HStack(alignment: .firstTextBaseline, spacing: Spacing.s2) {
			Text(words.percent(rate.rateE8))
				.font(.figures(.display, weight: .semibold))
			if rate.basis == .apy {
				Text(InterestWords.basis(.apy))
					.font(.text(.heading))
					.foregroundStyle(.textSecondary)
			}
		}
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(words.spokenRate(rate.rateE8, rate.basis))
		.accessibilityIdentifier("find.answer")
	}

	private func choice(_ rate: FoundInterestRate) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s0) {
			Text(words.percent(rate.rateE8))
				.font(.figures(.heading, weight: .semibold))
			if let method = rate.method {
				Text(InterestWords.method(method))
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
			}
		}
		.padding(.vertical, Spacing.s1)
	}

	private func money(_ amount: Int64) -> some View {
		Text(words.amount(amount)).font(.figures(.body))
	}

	@ViewBuilder private var footer: some View {
		switch model.step {
		case .first:
			cancel
			primary(words.askAgainButton(CivilDate.text(model.askOn)), id: "find.start") { _ in if await model.start() { dismiss() } }
		case .second:
			cancel
			primary(InterestWords.workItOut, id: "find.workOut") { _ in await model.workOut() }
		case .answer(let answer):
			if let found = model.found {
				if case .either = answer {
					Button(InterestWords.waitForNext) { run { _ in if await model.waitForNext() { dismiss() } } }
						.buttonStyle(.secondary)
						.accessibilityIdentifier("find.wait")
					primary(words.useRate(found.rateE8), id: "find.use") { await use(found, having: $0) }
				} else if found.isHigh {
					Button(words.useRate(found.rateE8)) { run { await use(found, having: $0) } }
						.buttonStyle(.secondary)
						.accessibilityIdentifier("find.use")
					primary(InterestWords.changeNumbers, id: "find.change") { _ in model.changeTheNumbers() }
				} else {
					Button(InterestWords.changeNumbers) { model.changeTheNumbers() }
						.buttonStyle(.secondary)
						.accessibilityIdentifier("find.change")
					primary(words.useRate(found.rateE8), id: "find.use") { await use(found, having: $0) }
				}
			} else {
				Button(InterestWords.showRegister) {
					dismiss()
					showRegister()
				}
				.buttonStyle(.secondary)
				.accessibilityIdentifier("find.register")
				primary(InterestWords.changeNumbers, id: "find.change") { _ in model.changeTheNumbers() }
			}
		}
	}

	private var cancel: some View {
		Button("Cancel", role: .cancel, action: close)
			.buttonStyle(.secondary)
	}

	private func close() {
		guard !back.isStillArriving() else { return }
		dismiss()
	}

	/// The press that closed the list of changes mustn't press something here too.
	private func reopened() {
		back.shownAgain()
		press.shownAgain()
	}

	private func primary(_ title: String, id: String, _ action: @escaping @MainActor (LinesToRead) async -> Void) -> some View {
		Button(title) { run(action) }
			.buttonStyle(.primary)
			.keyboardShortcut(.defaultAction)
			.disabled(model.isWorking)
			.accessibilityIdentifier(id)
	}

	private func run(_ action: @escaping @MainActor (LinesToRead) async -> Void) {
		guard let read = press.lines() else { return }
		Task { await action(read) }
	}

	private func use(_ found: FoundInterestRate, having read: LinesToRead) async {
		if model.needsEnvelope { return chooseEnvelope(found) }
		let said = model.adds, asked = model.rateWarning
		if await model.use(having: read) { return dismiss() }
		press.shownAgain()
		let news = [model.rateWarning == asked ? nil : model.rateWarning, model.adds == said ? nil : model.adds.map(words.usingRateAdds)].compactMap(\.self)
		if !news.isEmpty { AccessibilityNotification.Announcement(news.joined(separator: " ")).post() }
	}

	private func amount(_ field: AmountFieldModel, focus: Bool, id: String) -> some View {
		AmountTextField(field: field, takesFocus: focus) { _ in }
			.frame(width: 140)
			.accessibilityIdentifier(id)
	}

	private func day(_ title: String, _ value: Binding<Date>, in range: ClosedRange<Date>, id: String) -> some View {
		DatePicker(title, selection: value, in: range, displayedComponents: .date)
			.veritasDatePicker()
			.labelsHidden()
			.fixedSize()
			.accessibilityIdentifier(id)
	}
}

/// Interest's dialogs. One is open at a time, and one that leads to another gives way to it.
@MainActor
enum InterestSheet {
	case rates(InterestRatesModel)
	case savings(SavingsInterestModel)
	case loanDetails(LoanDetailsModel)
	case findRate(FindRateModel)

	/// `nil` when the account can't have one, or it couldn't be read.
	static func settings(for account: AccountDetail, in workspace: WorkspaceModel, rate: FoundInterestRate? = nil) async -> InterestSheet? {
		let id = account.id, today = WorkspaceModel.today()
		guard let interest = await workspace.report({ try await $0.accountInterest(id, today: today) }) else { return nil }
		switch interest.home {
		case .savings:
			guard let form = interest.savings else { return nil }
			let model = SavingsInterestModel(workspace: workspace, accountID: id, accountName: account.name, form: form, isOnBudget: !account.offBudget)
			if let rate { model.fill(rate) }
			return .savings(model)
		case .loan: return .loanDetails(LoanDetailsModel(workspace: workspace, accountID: id, accountName: account.name))
		case .none, .budgetLoan: return nil
		}
	}

	static func findRate(for account: AccountDetail, in workspace: WorkspaceModel) async -> InterestSheet? {
		let id = account.id, today = WorkspaceModel.today()
		guard let interest = await workspace.report({ try await $0.accountInterest(id, today: today) }) else { return nil }
		return .findRate(FindRateModel(
			workspace: workspace, accountID: id, accountName: account.name, isLoan: interest.loan != nil,
			balance: interest.loan?.owed ?? account.total, finding: interest.finding, known: interest.rate?.rateE8,
			needsEnvelope: !account.offBudget && interest.savings?.interest.categoryId == nil
		))
	}
}

extension View {
	func interestSheets(_ sheet: Binding<InterestSheet?>, in workspace: WorkspaceModel) -> some View {
		modifier(InterestSheets(sheet: sheet, workspace: workspace))
	}
}

private struct InterestSheets: ViewModifier {
	@Binding var sheet: InterestSheet?
	let workspace: WorkspaceModel

	func body(content: Content) -> some View {
		content
			.takeover(item: item { if case .rates(let model) = $0 { model } else { nil } }, size: .medium) { InterestRatesSheet(model: $0) }
			.takeover(item: item { if case .savings(let model) = $0 { model } else { nil } }, size: .small) { model in
				SavingsInterestSheet(model: model) { find(model.accountID) }
			}
			.takeover(item: item { if case .loanDetails(let model) = $0 { model } else { nil } }, size: .small) { model in
				LoanDetailsSheet(model: model) { find(model.accountID) }
			}
			.takeover(item: item { if case .findRate(let model) = $0 { model } else { nil } }, size: .small) { model in
				FindRateSheet(model: model) { rate in
					open(model.accountID) { await InterestSheet.settings(for: $0, in: workspace, rate: rate) }
				} showRegister: {
					workspace.go(to: .account(id: model.accountID), arrival: .drill)
				}
			}
	}

	/// The open dialog when it's this kind. A closing one leaves any other alone.
	private func item<Model: Identifiable>(_ model: @escaping (InterestSheet) -> Model?) -> Binding<Model?> {
		Binding(get: { sheet.flatMap(model) }, set: { if $0 == nil, sheet.flatMap(model) != nil { sheet = nil } })
	}

	private func find(_ accountID: String) {
		open(accountID, from: sheet) { await InterestSheet.findRate(for: $0, in: workspace) }
	}

	/// `from` is the dialog that asked. Nothing opens once that one is closed.
	private func open(_ accountID: String, from asking: InterestSheet? = nil, _ make: @escaping (AccountDetail) async -> InterestSheet?) {
		Task {
			guard let list = await workspace.report({ try await $0.accounts() }), let account = list.accounts.first(where: { $0.id == accountID }) else { return }
			guard let next = await make(account), asking == nil || sheet != nil else { return }
			sheet = next
		}
	}
}
