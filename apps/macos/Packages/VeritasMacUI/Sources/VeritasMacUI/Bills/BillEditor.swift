import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// R-BILL-1 and R-BILL-2: one bill's payee, money, schedule and posting.
/// Fields edit a copy; Save hands it to the model, which signs the amounts
/// and shows the core's `Invalid` message here.
struct BillEditor: View {
	@Environment(\.identities) private var identities
	let model: BillsModel
	@State private var editing: BillEditing
	@State private var amountKind: BillAmountKind
	@State private var low: AmountFieldModel
	@State private var high: AmountFieldModel
	@State private var showsMore: Bool
	@State private var showsHowWeMatch = false
	@State private var showsExtras: Bool
	@State private var counts = AmountSlots()
	@State private var picksIcon = false
	@State private var triedToSave = false
	@State private var press = SavePress()
	@State private var split: BillSplitModel
	@State private var loans: BillLoanModel
	@State private var isConfirmingPrincipal = false
	@State private var focusesPrincipal = false
	private let toasts: ToastCenter?
	@FocusState private var isNameFocused: Bool
	@AccessibilityFocusState private var isPrincipalFocused: Bool
	@Environment(\.dismissTakeover) private var dismiss

	static let weekdays: [BillWeekday] = [.sunday, .monday, .tuesday, .wednesday, .thursday, .friday, .saturday]

	init(model: BillsModel, editing: BillEditing, toasts: ToastCenter? = nil) {
		self.model = model
		self.toasts = toasts
		_editing = State(initialValue: editing)
		_split = State(initialValue: BillSplitModel(lines: editing.draft.lines, model: model))
		_loans = State(initialValue: BillLoanModel(model: model, bill: editing))
		let amount = editing.draft.amount.magnitudes
		_amountKind = State(initialValue: amount.kind)
		_low = State(initialValue: AmountFieldModel(amount: amount.low, style: model.numberStyle, reader: model.reader))
		_high = State(initialValue: AmountFieldModel(amount: amount.high, style: model.numberStyle, reader: model.reader))
		let rule = editing.rule
		let hasAdvanced = rule.map { !$0.patterns.isEmpty || $0.weekend != nil || $0.end != .never } ?? false
		_showsMore = State(initialValue: hasAdvanced)
		_showsExtras = State(initialValue: editing.extras.map { !$0.draft.conditions.isEmpty || !$0.draft.actions.isEmpty } ?? false)
	}

	private var title: String {
		if editing.isNew { return BillWords.newTitle(editing.filing) }
		return editing.id.flatMap(model.bill)?.name ?? BillWords.editTitle(editing.filing)
	}

	var body: some View {
		TakeoverDialog(title) {
			VStack(alignment: .leading, spacing: Spacing.s4) {
				if let id = editing.id, let bill = model.bill(id), BillsModel.warnsOfDoubleCount(bill), !model.dismissedCountedTwice.contains(id) {
					Notice(.info, BillWords.countedTwice(bill), lineLimit: nil) { model.dismissedCountedTwice.insert(id) }
						.accessibilityIdentifier("billEditor.countedTwice")
					if let how = BillWords.howWeMatch(bill) {
						MoreOptions(BillWords.how, identifier: "billEditor.howWeMatch", isExpanded: $showsHowWeMatch) {
							Text(how)
								.font(.text(.caption))
								.foregroundStyle(.textSecondary)
								.fixedSize(horizontal: false, vertical: true)
						}
					}
				}
				if editing.fixedParts {
					Text(BillWords.customParts)
						.font(.text(.caption))
						.foregroundStyle(.textSecondary)
						.accessibilityIdentifier("billEditor.customRule")
				}
				filing
				who
				if let bill = editing.id.flatMap(model.bill), let words = BillWords.replacesShutAccount(bill, with: editing) {
					Text(words)
						.font(.text(.caption))
						.foregroundStyle(.textSecondary)
						.fixedSize(horizontal: false, vertical: true)
						.padding(.leading, Spacing.s4)
						.accessibilityIdentifier("billEditor.replacesShutAccount")
				}
				loanCaption
				splitOffer
				money
				if split.isSplit { splitLines }
				schedule
				if let next = editing.detail?.nextDates, !next.isEmpty, editing.draft.date == editing.id.flatMap(model.bill)?.draft?.date {
					GroupedRows {
						LabeledRow("Next") {
							Text(BillWords.nextDates(next))
								.font(.figures(.body))
								.foregroundStyle(.textSecondary)
								.multilineTextAlignment(.trailing)
								.padding(.vertical, Spacing.s2)
								.accessibilityIdentifier("billEditor.nextDates")
						}
					}
				}
				if editing.extras != nil {
					MoreOptions(BillWords.extraSettings, identifier: "billEditor.moreExtras", isExpanded: $showsExtras) { extras }
				}
				if let problem {
					ProblemNote(text: problem)
						.accessibilityIdentifier("billEditor.problem")
						.revealsInDialog("billEditor.problem")
				}
			}
		} footer: {
			if let id = editing.id, model.hasUpgrade(id), !model.isReadOnly {
				Button("Revert Upgrade") {
					Task { await model.revertUpgrade(editing) }
				}
				.buttonStyle(.secondary)
				.help("Puts back the name and icon it had before the upgrade.")
				.accessibilityIdentifier("billEditor.revertUpgrade")
			}
			if editing.id.map(model.hasUpgrade) == true { Spacer() }
			Button("Cancel", role: .cancel) { dismiss() }
				.buttonStyle(.secondary)
				.accessibilityIdentifier("billEditor.cancel")
			SaveButton(saveTitle, press: press) {
				guard !press.isBusy else { return }
				if asksPrincipal, principal.confirmation != nil { isConfirmingPrincipal = true } else { save() }
			}
			.buttonStyle(.primary)
			.keyboardShortcut(.defaultAction)
			.disabled(model.isReadOnly)
			.accessibilityIdentifier("billEditor.save")
		}
		.task(id: "\(amountKind)|\(low.text)|\(high.text)") { await trackTypedAmount() }
		.task(id: formParts) { await read() }
		.task(id: [split.key, amountKind, low.text] as [AnyHashable]) { await divide() }
		.purposeConfirmation(principal.confirmation, isPresented: $isConfirmingPrincipal) { save() }
		.readsBeforeSaving(linesToRead, $press)
		.onChange(of: suggestionParts) { suggestIcon() }
		.takeover(isPresented: $picksIcon, size: .medium) {
			IconPicker(name: editing.draft.name ?? "", icon: editing.shownIcon) { choice in
				editing.shownIcon = choice
				editing.icon = choice
				editing.hasPickedIcon = true
				return nil
			}
		}
		.defaultFocus($isNameFocused, editing.isNew)
		.focusOnAppear($isNameFocused, when: editing.isNew)
		.environment(\.amountSlots, counts)
		.tracksUnsavedEdits(unsavedDraft)
		.containerIdentifier("sheet.billEditor")
	}

	private var linesToRead: LinesToRead { linesToRead(for: editing, amountKind) }

	private func linesToRead(for bill: BillEditing, _ kind: BillAmountKind) -> LinesToRead {
		var warnings: [String: String?] = [:]
		for index in bill.extras?.draft.conditions.indices ?? 0..<0 { warnings["extra\(index)"] = bill.warning(forExtraCondition: index) }
		return LinesToRead(warnings: warnings)
	}

	private var unsavedDraft: [AnyHashable] {
		var draft = editing.draft
		draft.amount = BillAmount(kind: amountKind, low: 0, high: 0)
		return [draft, editing.parties, editing.pickedFiling, editing.hasPickedIcon ? editing.icon : nil, editing.extras?.draft, amountKind, low.text, high.text, principal.createsEnvelope, principal.categoryID == loans.openedEnvelope ? nil : principal.categoryID, split.lines.map { [$0.target, $0.categoryID, $0.field.text] as [AnyHashable] }]
	}

	// MARK: Type and icon

	/// What the core reads to say which rows to show (BL-9).
	private var formParts: [AnyHashable] {
		[editing.parties, editing.pickedFiling, editing.draft.date, editing.draft.categoryId, amountKind, low.text, high.text]
	}

	private func read() async {
		var asking = editing
		asking.draft.amount = await typedAmount(in: asking)
		let asked = asking
		guard await model.read(&asking), editing.parties == asked.parties, editing.pickedFiling == asked.pickedFiling else { return }
		let answered = asking
		Motion.perform(.settle) { editing.answer(from: answered, to: asked) }
		await loans.take(editing)
	}

	private var suggestionParts: [String?] {
		[editing.draft.name, editing.draft.categoryId]
	}

	private func suggestIcon() {
		guard editing.isNew, !editing.hasPickedIcon else { return }
		let symbol = IconCatalog.suggestion(name: editing.draft.name ?? "", envelope: model.names.category(editing.draft.categoryId))
		editing.shownIcon = symbol.map(IconChoice.icon) ?? .letter
		editing.icon = editing.shownIcon
	}

	private var filing: some View {
		GroupedRows {
			BillTypeRow(filings: editing.form?.filings ?? [editing.filing], selection: Binding(get: { editing.filing }, set: { editing.pickedFiling = $0 }))
			divider
			LabeledRow("Icon") {
				HStack(spacing: Spacing.s2) {
					Button(IconWords.change) { picksIcon = true }
						.buttonStyle(.ghost)
						.accessibilityIdentifier("billEditor.changeIcon")
					IconTileButton(icon: editing.shownIcon, name: editing.draft.name ?? "", size: Size.iconTileLarge, identifier: "billEditor.icon") { picksIcon = true }
				}
				.padding(.vertical, Spacing.s2)
			}
		}
	}

	// MARK: Extra settings

	/// Fred's BL-2: the rule's other conditions and actions, which Actual runs
	/// with the bill's rule. The bill's own fields aren't offered here.
	private var extras: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			let conditions = editing.extras?.conditionRows.rows ?? []
			let actions = editing.extras?.actionRows(line: 0) ?? []
			if !conditions.isEmpty || !actions.isEmpty {
				GroupedRows {
					ForEach(conditions) { row in
						if row.index > 0 { divider }
						RuleConditionRow(
							editing: extrasBinding, id: row.id, context: model,
							fields: RuleMenus.billExtraConditionFields, prefix: "billEditor.extra",
							warning: linesToRead.warnings["extra\(row.index)"]
						)
					}
					ForEach(actions) { row in
						if row != actions.first || !conditions.isEmpty { divider }
						RuleActionRow(
							editing: extrasBinding, id: row.id, context: model,
							choices: RuleMenus.billExtraActions, prefix: "billEditor.extra"
						)
					}
				}
			}
			HStack(spacing: Spacing.s4) {
				Button {
					editing.extras?.addBillExtraCondition()
				} label: {
					Label("Add Condition", systemImage: "plus")
				}
				.accessibilityIdentifier("billEditor.extra.addCondition")
				Button {
					editing.extras?.addAction(line: 0, today: WorkspaceModel.today(), choices: RuleMenus.billExtraActions)
				} label: {
					Label("Add Action", systemImage: "plus")
				}
				.accessibilityIdentifier("billEditor.extra.addAction")
			}
			.buttonStyle(.accentLink)
		}
		.containerIdentifier("billEditor.extras")
	}

	private func trackTypedAmount() async {
		guard editing.extras != nil else { return }
		editing.draft.amount = await typedAmount(in: editing)
	}

	private func typedAmount(in bill: BillEditing) async -> BillAmount {
		let lowAmount = await low.peek() ?? bill.draft.amount.low
		let highAmount = amountKind == .between ? await high.peek() ?? bill.draft.amount.high : lowAmount
		return BillAmount(kind: amountKind, low: lowAmount, high: highAmount)
	}

	private var extrasBinding: Binding<RuleEditing> {
		Binding(
			get: { editing.extras ?? RuleEditing(id: nil, draft: RuleDraft(stage: .default, conditionsOp: .and, conditions: [], actions: [])) },
			set: { editing.extras = $0 }
		)
	}

	// MARK: Who

	private var who: some View {
		GroupedRows {
			if editing.filing == .scheduled {
				LabeledRow(BillWords.whatHappens) {
					Picker(BillWords.whatHappens, selection: Binding(get: { editing.parties.happens }, set: { choice in Motion.perform(.settle) { editing.turn(to: choice) } })) {
						ForEach([BillHappens.paySomeone, .getPaid, .moveMoney], id: \.self) { Text(BillWords.happens($0)).tag($0) }
					}
					.segmentedChoice()
					.accessibilityIdentifier("billEditor.whatHappens")
				}
				divider
			}
			LabeledRow("Name") {
				TextField("Name", text: Binding(get: { editing.draft.name ?? "" }, set: { if !($0.isEmpty && editing.draft.name == nil) { editing.draft.name = $0 } }))
					.veritasField()
					.labelsHidden()
					.frame(width: 320)
					.focused($isNameFocused)
					.accessibilityIdentifier("billEditor.name")
			}
			divider
			switch editing.parties.happens {
			case .paySomeone:
				party(BillWords.pay, $editing.parties.to, id: "pay", spoken: "Pay, who gets the money", lists: editing.filing == .scheduled ? .people : .everyone)
				divider
				party(BillWords.from, $editing.parties.from, id: "from", spoken: "From, the account that pays", lists: .accounts)
			case .getPaid:
				party(BillWords.from, $editing.parties.from, id: "from", spoken: "From, who pays you", lists: editing.filing == .scheduled ? .people : .everyone)
				divider
				party(BillWords.into, $editing.parties.to, id: "into", spoken: "Into, the account the money goes into", lists: .accounts)
			case .moveMoney:
				party(BillWords.from, $editing.parties.from, id: "from", spoken: "From, the account the money leaves", lists: .accounts)
				divider
				party(BillWords.to, $editing.parties.to, id: "to", spoken: "To, the account that gets the money", lists: .accounts)
			}
			if split.isSplit {
				EmptyView()
			} else if asksPrincipal {
				divider
				PurposeEnvelopeRows(purpose: principal, title: BillWords.principal)
					.containerIdentifier("billEditor.principal")
					.accessibilityFocused($isPrincipalFocused)
					.onAppear {
						guard focusesPrincipal else { return }
						focusesPrincipal = false
						Task { isPrincipalFocused = true }
					}
				if let principalProblem {
					ProblemNote(text: principalProblem)
						.frame(maxWidth: .infinity, alignment: .leading)
						.padding(.horizontal, Spacing.s4)
						.padding(.bottom, Spacing.s2)
						.accessibilityIdentifier("billEditor.principal.problem")
						.revealsInDialog("billEditor.principal.problem")
				}
			} else if editing.form.map({ $0.envelopes != .hidden }) ?? true {
				divider
				LabeledRow("Envelope") {
					Picker("Envelope", selection: envelope) {
						Text(editing.movesMoney ? "None" : EnvelopeWords.uncategorized).tag(EnvelopeChoice.envelope(nil))
						ForEach(envelopeGroups, id: \.id) { group in
							Section(group.name) {
								ForEach(group.envelopes, id: \.id) { envelope in
									Text(envelope.name).tag(EnvelopeChoice.envelope(envelope.id))
								}
							}
						}
						Divider()
						Text(BillWords.splitEllipsis).tag(EnvelopeChoice.split)
					}
					.formPicker()
					.accessibilityIdentifier("billEditor.category")
				}
			}
		}
	}

	private var envelopeGroups: [EnvelopeGroup] {
		guard editing.form?.envelopes == .noIncome else { return model.names.categoryGroups }
		return model.names.categoryGroups.compactMap { group in
			guard group.isIncome else { return group }
			// The stored one stays as it is until it's changed.
			var kept = group
			kept.envelopes.removeAll { $0.id != editing.draft.categoryId }
			return kept.envelopes.isEmpty ? nil : kept
		}
	}

	private enum Listed {
		case accounts
		case people
		case everyone
	}

	/// One side of the money: Pay, From, Into or To.
	private func party(_ title: String, _ side: Binding<BillParty?>, id: String, spoken: String, lists: Listed) -> some View {
		LabeledRow(title) {
			Picker(title, selection: side) {
				Text("None").tag(BillParty?.none)
				switch lists {
				case .accounts: accountChoices(with: side.wrappedValue)
				case .people: peopleChoices
				case .everyone:
					Section(BillWords.yourAccounts) { accountChoices(with: side.wrappedValue) }
					Section(BillWords.everyoneElse) { peopleChoices }
				}
			}
			.formPicker()
			.accessibilityLabel(spoken)
			.accessibilityIdentifier("billEditor.\(id)")
		}
	}

	private func accountChoices(with chosen: BillParty?) -> some View {
		ForEach(accounts(with: chosen), id: \.id) { account in
			AccountMenuLabel(name: account.name, shown: identities.shown(forAccount: account.id, name: account.name), account: account.id)
				.tag(BillParty?.some(.account(accountId: account.id)))
		}
	}

	private var peopleChoices: some View {
		ForEach(model.names.payees.filter { $0.transferAccountId == nil }, id: \.id) { payee in
			Text(payee.name).tag(BillParty?.some(.payee(payeeId: payee.id)))
		}
	}

	private enum EnvelopeChoice: Hashable {
		case envelope(String?)
		case split
	}

	private var envelope: Binding<EnvelopeChoice> {
		Binding(get: { .envelope(editing.draft.categoryId) }, set: { choice in
			switch choice {
			case .envelope(let id): editing.draft.categoryId = id
			case .split: Motion.perform(.settle) { split.start(envelope: editing.draft.categoryId) }
			}
		})
	}

	// MARK: A bill that pays a loan, or has lines

	private var principal: TransferPurposeModel { loans.principal }
	private var paysLoan: Bool { loans.loan != nil && !split.isSplit }
	private var splitsInterest: Bool { editing.parties.splitsInterest }
	private var asksPrincipal: Bool { paysLoan || splitsInterest }

	private var principalProblem: String? { asksPrincipal && triedToSave && !principal.isAnswered ? BillWords.chooseEnvelope : nil }

	private var loanNote: String? {
		if let loan = loans.loan { return loan.hasPaymentsOutside ? BillWords.staysSpending(loan.name) : nil }
		guard let opened = loans.opened, case .payee = editing.parties.to else { return nil }
		return BillWords.becomesSpending(opened.name)
	}

	@ViewBuilder private var loanCaption: some View {
		if loanNote != nil || (paysLoan && (principal.reclassifies ?? 0) > 0) {
			VStack(alignment: .leading, spacing: Spacing.s1) {
				if let loanNote {
					Text(loanNote)
						.font(.text(.caption))
						.foregroundStyle(.textSecondary)
						.fixedSize(horizontal: false, vertical: true)
						.accessibilityIdentifier("billEditor.loan")
				}
				if paysLoan { PurposeReclassifies(purpose: principal) }
			}
			.padding(.leading, Spacing.s4)
		}
	}

	/// All of a payment kept on the loan's side comes off the loan, until its interest is split off (BL-9 rules 10 to 13).
	@ViewBuilder private var splitOffer: some View {
		if let offer = editing.form?.split, offer.whole > 0, !split.isSplit {
			VStack(alignment: .leading, spacing: Spacing.s1) {
				if splitsInterest {
					let lines = BillWords.splitLines(offer, format: model.format)
					ForEach(lines.dropLast(), id: \.self) { Text($0) }
					HStack(alignment: .firstTextBaseline, spacing: Spacing.s1) {
						Text(lines.last ?? "")
						Button(BillWords.keepWhole) { splitInterest(false) }
							.buttonStyle(.accentLink)
							.accessibilityIdentifier("billEditor.keepWhole")
					}
				} else {
					HStack(alignment: .firstTextBaseline, spacing: Spacing.s1) {
						Text(BillWords.comesOffTheLoan(model.format.amount(offer.whole)))
						Button(BillWords.splitInterest) { splitInterest(true) }
							.buttonStyle(.accentLink)
							.disabled(model.isReadOnly)
							.accessibilityIdentifier("billEditor.splitInterest")
					}
				}
			}
			.font(.text(.caption))
			.foregroundStyle(.textSecondary)
			.fixedSize(horizontal: false, vertical: true)
			.padding(.leading, Spacing.s4)
			.containerIdentifier("billEditor.split.offer")
		}
	}

	private func splitInterest(_ splits: Bool) {
		triedToSave = false
		Motion.perform(.settle) { editing.parties.splitsInterest = splits }
		focusesPrincipal = splits
		guard splits, let offer = editing.form?.split else { return }
		AccessibilityNotification.Announcement(BillWords.splitLines(offer, format: model.format).joined(separator: " ")).post()
	}

	/// The bill's own account, which its lines can't move money to.
	private var ownAccount: String? {
		guard case .account(let id)? = editing.own else { return nil }
		return id
	}

	private var lineAccounts: [PayeeDetail] {
		SplitTarget.accounts(payees: model.names.payees, accounts: model.names.accounts, besides: ownAccount)
	}

	private var splitLines: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			SectionHeader(BillWords.split) {
				Button { split.add() } label: { Label(BillWords.addSplitLine, systemImage: "plus") }
					.buttonStyle(.ghost)
					.controlSize(.small)
					.disabled(model.isReadOnly)
					.accessibilityIdentifier("billEditor.addLine")
			}
			GroupedRows {
				ForEach(split.lines) { line in
					if line.id != split.lines.first?.id { divider }
					splitLine(line)
				}
			}
		}
		.containerIdentifier("billEditor.split")
	}

	private func splitLine(_ line: BillSplitModel.Line) -> some View {
		@Bindable var line = line
		let isRest = split.isRest(line)
		let rest = split.rest.map(model.format.amount) ?? ""
		return SplitLineRow(
			target: Binding(get: { line.target }, set: { target in
				Task { await split.choose(target, for: line, account: ownAccount, isIncome: editing.receives) }
			}),
			envelope: $line.categoryID, groups: model.names.categoryGroups.filter { !$0.hidden }, accounts: lineAccounts, receives: nil,
			asksEnvelope: isOutsideBudget(line.target), identifier: "billEditor.line", spokenAmount: isRest ? "\(BillWords.theRest), \(rest)" : line.field.text,
			takeRest: isRest ? nil : { split.takeRest(line) }
		) {
			Motion.perform(.settle) { remove(line) }
		} amount: {
			if isRest {
				HStack(alignment: .firstTextBaseline, spacing: Spacing.s2) {
					Text(BillWords.theRest).foregroundStyle(.textSecondary)
					if !rest.isEmpty { Text(rest).font(.figures(.body)) }
				}
				.padding(.trailing, BillPaySheet.figureInset)
				.frame(width: Self.splitAmountWidth, alignment: .trailing)
			} else {
				amountField(line.field, identifier: "billEditor.line.amount", width: Self.splitAmountWidth)
			}
		} notes: {
			EmptyView()
		}
	}

	private static let splitAmountWidth: CGFloat = 156

	private func isOutsideBudget(_ target: SplitTarget) -> Bool {
		guard case .account(let payee) = target, let account = model.names.payees.first(where: { $0.id == payee })?.transferAccountId else { return false }
		return model.names.accounts.contains { $0.id == account && $0.offBudget }
	}

	/// The last line left is the whole bill's again.
	private func remove(_ line: BillSplitModel.Line) {
		guard let last = split.remove(line) else { return }
		editing.draft.categoryId = last.categoryId
		if let party = model.names.party(last.payeeId) { editing.other = party }
	}

	/// A range has no one figure to divide until it posts.
	private func divide() async {
		guard split.isSplit else { return }
		let total = amountKind == .between ? nil : await low.peek()
		guard !Task.isCancelled else { return }
		await split.refresh(total: total)
	}

	/// Open accounts, plus the row's own if it has since closed.
	private func accounts(with chosen: BillParty?) -> [AccountDetail] {
		let open = model.names.openAccounts
		guard case .account(let id)? = chosen, !open.contains(where: { $0.id == id }),
			let current = model.names.accounts.first(where: { $0.id == id })
		else { return open }
		return open + [current]
	}

	// MARK: Money

	private var money: some View {
		GroupedRows {
			LabeledRow("Amount") {
				HStack(spacing: Spacing.s2) {
					Picker("Amount", selection: $amountKind) {
						Text("Exactly").tag(BillAmountKind.exact)
						Text("About").tag(BillAmountKind.about)
						Text("Between").tag(BillAmountKind.between)
					}
					.labelsHidden()
					.fixedSize()
					.accessibilityIdentifier("billEditor.amountKind")
					amountField(low, identifier: "billEditor.amount", label: amountKind == .between ? "Lowest amount" : nil)
					if amountKind == .between {
						Text("and").foregroundStyle(.textSecondary)
						amountField(high, identifier: "billEditor.amountHigh", label: "Highest amount")
					}
				}
			}
			divider
			VStack(alignment: .leading, spacing: 0) {
				LabeledRow(whenDue) {
					Picker(whenDue, selection: $editing.draft.autoPost) {
						Text(BillWords.addsItself).tag(true)
						Text(BillWords.youMark(editing.parties.happens)).tag(false)
					}
					.segmentedChoice()
					.accessibilityHint(estimate ?? "")
					.accessibilityIdentifier("billEditor.whenDue")
				}
				if let estimate {
					Text(estimate)
						.font(.text(.caption))
						.foregroundStyle(.textSecondary)
						.fixedSize(horizontal: false, vertical: true)
						.padding(.horizontal, Spacing.s4)
						.padding(.top, Spacing.s1)
						.padding(.bottom, Spacing.s2)
						.accessibilityIdentifier("billEditor.estimate")
				}
			}
		}
	}

	private var whenDue: String { BillWords.whenDue(editing.filing, editing.parties.happens) }

	private var estimate: String? {
		guard editing.draft.autoPost, let adds = editing.form?.adds, adds != 0 else { return nil }
		return BillWords.estimate(amountKind, adds: model.format.amount(adds), isBill: editing.filing == .bill && editing.parties.happens == .paySomeone)
	}

	private func amountField(_ field: AmountFieldModel, identifier: String, width: CGFloat = 120, label: String? = nil) -> some View {
		AmountTextField(field: field, takesFocus: false, label: label)
		.frame(width: width)
		.accessibilityIdentifier(identifier)
	}

	// MARK: Schedule

	private var schedule: some View {
		VStack(alignment: .leading, spacing: Spacing.s4) {
			scheduleRows
			if let rule = editing.rule {
				MoreOptions("More Date Options", identifier: "billEditor.more", isExpanded: $showsMore) {
					GroupedRows {
						if rule.frequency == .monthly {
							patterns(rule)
							divider
						}
						LabeledRow("Weekends") {
							Picker("Weekends", selection: Binding(get: { rule.weekend }, set: { editing.rule?.weekend = $0 })) {
								Text("Keep the date").tag(BillWeekend?.none)
								Text("Friday before").tag(BillWeekend?.some(.fridayBefore))
								Text("Monday after").tag(BillWeekend?.some(.mondayAfter))
							}
							.labelsHidden()
							.fixedSize()
							.accessibilityIdentifier("billEditor.weekend")
						}
						divider
						LabeledRow("Ends") {
							ends(rule)
						}
					}
				}
			}
		}
	}

	private var scheduleRows: some View {
		GroupedRows {
			LabeledRow("How often") {
				HStack(spacing: Spacing.s3) {
					Text(BillWords.schedule(editing.draft.date))
						.foregroundStyle(.textSecondary)
						.multilineTextAlignment(.trailing)
						.fixedSize(horizontal: false, vertical: true)
						.padding(.vertical, Spacing.s1)
					Picker("How often", selection: $editing.repeats) {
						Text("Once").tag(false)
						Text("Repeats").tag(true)
					}
					.segmentedChoice()
					.accessibilityIdentifier("billEditor.repeats")
				}
			}
			divider
			LabeledRow(editing.repeats ? "Starts" : "Date") {
				datePicker(
					Binding(get: { editing.firstDate }, set: { editing.firstDate = $0 }),
					in: editing.repeats ? Self.startDates : Self.dueDates,
					identifier: "billEditor.date"
				)
			}
			if let rule = editing.rule {
				divider
				LabeledRow("Every") {
					HStack(spacing: Spacing.s2) {
						countField(Binding(get: { rule.interval }, set: { editing.rule?.interval = $0 }), unreadable: BillWords.enterInterval(rule.frequency), identifier: "billEditor.interval")
						Picker("Every", selection: Binding(get: { rule.frequency }, set: { setFrequency($0) })) {
							ForEach([BillFrequency.daily, .weekly, .monthly, .yearly], id: \.self) { frequency in
								Text(BillWords.unit(frequency, count: rule.interval)).tag(frequency)
							}
						}
						.labelsHidden()
						.fixedSize()
						.accessibilityIdentifier("billEditor.frequency")
					}
				}
			}
		}
	}

	private func setFrequency(_ frequency: BillFrequency) {
		editing.rule?.frequency = frequency
		if frequency != .monthly { editing.rule?.patterns = [] }
	}

	private func patterns(_ rule: BillRepeat) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			HStack {
				Text("On")
				Spacer(minLength: Spacing.s4)
				Button {
					editing.rule?.patterns.append(.day(day: Int8(rule.start.suffix(2)) ?? 1))
				} label: {
					Label("Add a Day", systemImage: "plus")
				}
				.buttonStyle(.ghost)
				.controlSize(.small)
				.accessibilityIdentifier("billEditor.addPattern")
			}
			ForEach(Array(rule.patterns.enumerated()), id: \.offset) { index, _ in
				PatternRow(pattern: Binding(
					get: { editing.rule?.patterns[safe: index] ?? .day(day: 1) },
					set: { editing.rule?.patterns[index] = $0 }
				)) {
					editing.rule?.patterns.remove(at: index)
				}
				.accessibilityIdentifier("billEditor.pattern.\(index)")
			}
		}
		.font(.text(.body))
		.padding(.horizontal, Spacing.s4)
		.padding(.vertical, Spacing.s2)
		.frame(minHeight: Size.row)
	}

	private enum EndKind: Hashable {
		case never
		case after
		case onDate
	}

	private func ends(_ rule: BillRepeat) -> some View {
		let kind: EndKind = switch rule.end {
		case .never: .never
		case .afterOccurrences: .after
		case .onDate: .onDate
		}
		return HStack(spacing: Spacing.s2) {
			Picker("Ends", selection: Binding(get: { kind }, set: { setEnd($0, rule: rule) })) {
				Text("Never").tag(EndKind.never)
				Text("After").tag(EndKind.after)
				Text("On a date").tag(EndKind.onDate)
			}
			.labelsHidden()
			.fixedSize()
			.accessibilityIdentifier("billEditor.end")
			switch rule.end {
			case .afterOccurrences(let count):
				countField(Binding(get: { count }, set: { editing.rule?.end = .afterOccurrences(count: $0) }), unreadable: BillWords.enterTimes, identifier: "billEditor.endCount")
				Text(count == 1 ? "time" : "times").foregroundStyle(.textSecondary)
			case .onDate(let date):
				datePicker(Binding(get: { date }, set: { editing.rule?.end = .onDate(date: $0) }), in: Self.dueDates, identifier: "billEditor.endDate")
			case .never:
				EmptyView()
			}
		}
	}

	private func setEnd(_ kind: EndKind, rule: BillRepeat) {
		switch kind {
		case .never: editing.rule?.end = .never
		case .after: editing.rule?.end = .afterOccurrences(count: 12)
		case .onDate: editing.rule?.end = .onDate(date: rule.start)
		}
	}

	// MARK: Parts

	private var divider: some View {
		Divider().padding(.leading, Spacing.s4)
	}

	/// The core's range for a bill's dates (bills.md BL-4). A repeat may
	/// start earlier, as a loan from 1992 does.
	private static let lastDate = CivilDate.date("2099-12-31") ?? .distantFuture
	private static let dueDates = (CivilDate.date("1995-01-01") ?? .distantPast)...lastDate
	private static let startDates = Date.distantPast...lastDate

	/// A stored date outside `range` widens it, because the picker would
	/// otherwise show and save the nearest date in range instead. Saving then
	/// names the stored date in the core's refusal.
	private func datePicker(_ text: Binding<String>, in range: ClosedRange<Date>, identifier: String) -> some View {
		let stored = CivilDate.date(text.wrappedValue)
		let shown = stored.map { min(range.lowerBound, $0)...max(range.upperBound, $0) } ?? range
		return DatePicker(
			"Date",
			selection: Binding(get: { stored ?? AppClock.shared.now }, set: { text.wrappedValue = CivilDate.text($0) }),
			in: shown,
			displayedComponents: .date
		)
		.veritasDatePicker()
		.labelsHidden()
		.fixedSize()
		.accessibilityIdentifier(identifier)
	}

	private func countField(_ value: Binding<UInt32>, unreadable: String, identifier: String) -> some View {
		HStack(spacing: Spacing.s0) {
			NumberField("Count", count: value.wrappedValue, unreadable: unreadable) { value.wrappedValue = $0 }
				.frame(width: 48)
				.accessibilityIdentifier(identifier)
			Stepper("Count", value: value, in: 1...999)
				.labelsHidden()
		}
	}

	/// The rows as they're saved. One that turns out to pay a loan goes on only when Principal has nothing to ask.
	private func readForSaving(_ saving: inout BillEditing) async -> Bool {
		let asked = asksPrincipal
		let before = saving
		let isReady = await model.readForSaving(&saving)
		editing.answer(from: saving, to: before)
		await loans.take(saving)
		guard isReady else { return false }
		guard asksPrincipal else { return true }
		if !asked, principal.confirmation != nil { isConfirmingPrincipal = true }
		return principal.isAnswered && (asked || principal.confirmation == nil)
	}

	private var saveTitle: String { editing.isNew ? "Create" : "Save" }
	private var problem: String? { model.editing?.problem ?? low.problem ?? (amountKind == .between ? high.problem : nil) ?? split.problem ?? counts.problem }

	private func save() {
		guard !press.isBusy, !NSEvent.isRepeatClick(), press.lines() != nil else { return }
		triedToSave = true
		guard !asksPrincipal || principal.isAnswered else {
			AccessibilityNotification.Announcement(BillWords.chooseEnvelope).post()
			return
		}
		$press.save(saveTitle, lines: { linesToRead }, why: { problem ?? principalProblem }, by: write) { _ in }
	}

	private func write(having read: LinesToRead) async -> Bool {
		guard await counts.commitAll() else { return false }
		guard let lowAmount = await low.commit() else { return false }
		var highAmount = lowAmount
		if amountKind == .between {
			guard let amount = await high.commit() else { return false }
			highAmount = amount
		}
		var saving = editing
		let kind = amountKind
		guard await split.write(to: &saving.draft) else { return false }
		saving.draft.amount = BillAmount(kind: kind, low: lowAmount, high: highAmount)
		guard await readForSaving(&saving) else { return false }
		if asksPrincipal { saving.draft.categoryId = principal.categoryID }
		let lines = linesToRead(for: saving, kind)
		guard !lines.hasNew(since: read) else {
			await trackTypedAmount()
			return false
		}
		guard !lines.stops(read) else { return false }
		let before = saving.id.flatMap(model.bill)
		guard await model.save(saving, principal: asksPrincipal ? principal : nil) else { return false }
		if let before, before.filing.page != saving.filing.page {
			toasts?.offerUndo(BillWords.moved(before.nameInSentence, to: saving.filing), icon: .moved, in: model.workspace)
		}
		return true
	}
}

/// One monthly day: a day of the month, the last day, or the nth weekday.
private struct PatternRow: View {
	@Binding var pattern: BillRepeatPattern
	let remove: () -> Void

	private enum Kind: Hashable {
		case day
		case lastDay
		case weekday
	}

	private var kind: Kind {
		switch pattern {
		case .day(let day): day == -1 ? .lastDay : .day
		case .weekday: .weekday
		}
	}

	var body: some View {
		HStack(spacing: Spacing.s2) {
			Picker("Kind", selection: Binding(get: { kind }, set: setKind)) {
				Text("Day").tag(Kind.day)
				Text("Last day").tag(Kind.lastDay)
				Text("Weekday").tag(Kind.weekday)
			}
			.labelsHidden()
			.fixedSize()
			switch pattern {
			case .day(let day) where day > 0:
				Picker("Day", selection: Binding(get: { day }, set: { pattern = .day(day: $0) })) {
					ForEach(Int8(1)...31, id: \.self) { day in
						Text(BillWords.ordinal(Int(day))).tag(day)
					}
				}
				.labelsHidden()
				.fixedSize()
			case .weekday(let weekday, let nth):
				Picker("Which", selection: Binding(get: { nth }, set: { pattern = .weekday(weekday: weekday, nth: $0) })) {
					ForEach([Int8(1), 2, 3, 4, 5], id: \.self) { nth in
						Text(BillWords.ordinal(Int(nth))).tag(nth)
					}
					Text("Last").tag(Int8(-1))
				}
				.labelsHidden()
				.fixedSize()
				Picker("Weekday", selection: Binding(get: { weekday }, set: { pattern = .weekday(weekday: $0, nth: nth) })) {
					ForEach(BillEditor.weekdays, id: \.self) { weekday in
						Text(BillWords.weekday(weekday)).tag(weekday)
					}
				}
				.labelsHidden()
				.fixedSize()
			default:
				EmptyView()
			}
			Spacer()
			Button(action: remove) {
				Image(systemName: "minus.circle")
			}
			.buttonStyle(.icon)
			.accessibilityLabel("Remove")
		}
	}

	private func setKind(_ kind: Kind) {
		switch kind {
		case .day: pattern = .day(day: 1)
		case .lastDay: pattern = .day(day: -1)
		case .weekday: pattern = .weekday(weekday: .monday, nth: 1)
		}
	}
}
