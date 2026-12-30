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
	@State private var showsExtras: Bool
	@State private var extraAmounts = AmountSlots()
	@State private var counts = AmountSlots()
	@State private var picksIcon = false
	@State private var triedToSave = false
	@State private var press = SavePress()
	/// Where another choice in the editor moved it, until it's back or the person files it themselves.
	@State private var turnedInto: BillFiling?
	@State private var chosenFiling: BillFiling
	@State private var split: BillSplitModel
	@State private var loans: BillLoanModel
	@State private var isConfirmingPrincipal = false
	private let toasts: ToastCenter?
	@FocusState private var isNameFocused: Bool
	@Environment(\.dismissTakeover) private var dismiss

	static let weekdays: [BillWeekday] = [.sunday, .monday, .tuesday, .wednesday, .thursday, .friday, .saturday]

	init(model: BillsModel, editing: BillEditing, toasts: ToastCenter? = nil) {
		self.model = model
		self.toasts = toasts
		_chosenFiling = State(initialValue: editing.filing)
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
				}
				if editing.fixedParts {
					Text(BillWords.customParts)
						.font(.text(.caption))
						.foregroundStyle(.textSecondary)
						.accessibilityIdentifier("billEditor.customRule")
				}
				filing
				who
				if let bill = editing.id.flatMap(model.bill), let words = BillWords.replacesShutAccount(bill, with: editing.draft) {
					Text(words)
						.font(.text(.caption))
						.foregroundStyle(.textSecondary)
						.fixedSize(horizontal: false, vertical: true)
						.accessibilityIdentifier("billEditor.replacesShutAccount")
				}
				loanCaption
				money
				if split.isSplit { splitLines }
				schedule
				if let next = editing.detail?.nextDates, !next.isEmpty, editing.draft.date == editing.id.flatMap(model.bill)?.draft?.date {
					GroupedRows {
						LabeledRow("Next") {
							Text(BillWords.nextDates(next))
								.font(.figures(.body))
								.foregroundStyle(.textSecondary)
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
				if paysLoan, principal.confirmation != nil { isConfirmingPrincipal = true } else { save() }
			}
			.buttonStyle(.primary)
			.keyboardShortcut(.defaultAction)
			.disabled(model.isReadOnly)
			.accessibilityIdentifier("billEditor.save")
		}
		.task(id: "\(amountKind)|\(low.text)|\(high.text)") { await trackTypedAmount() }
		.task(id: directionParts) { await turn() }
		.task(id: editing.draft.payeeId) { await loans.read(payee: editing.draft.payeeId, envelope: editing.draft.categoryId) }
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
		var warnings = ["estimate": bill.draft.autoPost ? BillWords.estimate(kind) : nil]
		for index in bill.extras?.draft.conditions.indices ?? 0..<0 { warnings["extra\(index)"] = bill.warning(forExtraCondition: index) }
		return LinesToRead(warnings: warnings)
	}

	private var unsavedDraft: [AnyHashable] {
		var draft = editing.draft
		draft.amount = BillAmount(kind: amountKind, low: 0, high: 0)
		return [draft, editing.isIncome, editing.pickedFiling, editing.hasPickedIcon ? editing.icon : nil, editing.extras?.draft, amountKind, low.text, high.text, principal.createsEnvelope, principal.categoryID == loans.openedEnvelope ? nil : principal.categoryID, split.lines.map { [$0.target, $0.categoryID, $0.field.text] as [AnyHashable] }]
	}

	// MARK: Type and icon

	/// What the core reads to say which types it can be (BL-7 rules 1 and 4).
	private var directionParts: [AnyHashable] {
		[editing.isIncome, editing.repeats, editing.draft.accountId, editing.draft.payeeId, editing.draft.categoryId]
	}

	private func turn() async {
		guard let choices = await model.filingChoices(for: editing), !Task.isCancelled else { return }
		editing.filingChoices = choices
		turnedInto = editing.filing == chosenFiling ? nil : editing.filing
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
			LabeledRow("Type") {
				Picker("Type", selection: Binding(get: { editing.filing }, set: { file($0) })) {
					ForEach(editing.filingChoices?.allowed ?? [editing.filing], id: \.self) { Text(BillWords.filing($0)).tag($0) }
				}
				.segmentedChoice()
				.accessibilityIdentifier("billEditor.filing")
			}
			if let turnedInto {
				divider
				Text(BillWords.isNow(turnedInto))
					.font(.text(.body))
					.foregroundStyle(.textSecondary)
					.padding(.horizontal, Spacing.s4)
					.padding(.vertical, Spacing.s2)
					.frame(maxWidth: .infinity, minHeight: Size.row, alignment: .leading)
					.accessibilityIdentifier("billEditor.turned")
			}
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

	private func file(_ filing: BillFiling) {
		editing.pickedFiling = filing
		chosenFiling = filing
		turnedInto = nil
	}

	// MARK: Extra settings

	/// Fred's BL-2: the rule's other conditions and actions, which Actual runs
	/// with the bill's rule. The bill's own fields aren't offered here.
	private var extras: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			let conditions = editing.extras?.draft.conditions.indices.map { $0 } ?? []
			let actions = editing.extras?.draft.actions.indices.filter { editing.extras?.draft.actions[$0].splitIndex == 0 } ?? []
			if !conditions.isEmpty || !actions.isEmpty {
				GroupedRows {
					ForEach(conditions, id: \.self) { index in
						if index > 0 { divider }
						RuleConditionRow(
							editing: extrasBinding, index: index, context: model, amounts: extraAmounts,
							fields: RuleMenus.billExtraConditionFields, prefix: "billEditor.extra",
							warning: linesToRead.warnings["extra\(index)"]
						)
					}
					ForEach(actions, id: \.self) { index in
						if index > 0 || !conditions.isEmpty { divider }
						RuleActionRow(
							editing: extrasBinding, index: index, context: model, amounts: extraAmounts,
							choices: RuleMenus.billExtraActions, prefix: "billEditor.extra"
						)
					}
				}
			}
			HStack(spacing: Spacing.s4) {
				Button {
					extraAmounts.reset()
					editing.extras?.addBillExtraCondition()
				} label: {
					Label("Add Condition", systemImage: "plus")
				}
				.accessibilityIdentifier("billEditor.extra.addCondition")
				Button {
					extraAmounts.reset()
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
		let lowAmount = await low.peek() ?? editing.draft.amount.low
		let highAmount = amountKind == .between ? await high.peek() ?? editing.draft.amount.high : lowAmount
		editing.draft.amount = BillAmount(kind: amountKind, low: lowAmount, high: highAmount)
	}

	private var extrasBinding: Binding<RuleEditing> {
		Binding(
			get: { editing.extras ?? RuleEditing(id: nil, draft: RuleDraft(stage: .default, conditionsOp: .and, conditions: [], actions: [])) },
			set: { editing.extras = $0 }
		)
	}

	/// The payee is another of your accounts, so having no envelope isn't something to fix.
	private var movesMoney: Bool {
		model.names.payees.first { $0.id == editing.draft.payeeId }?.transferAccountId != nil
	}

	// MARK: Who

	private var who: some View {
		GroupedRows {
			LabeledRow("Name") {
				TextField("Name", text: Binding(get: { editing.draft.name ?? "" }, set: { if !($0.isEmpty && editing.draft.name == nil) { editing.draft.name = $0 } }))
					.veritasField()
					.labelsHidden()
					.frame(width: 320)
					.focused($isNameFocused)
					.accessibilityIdentifier("billEditor.name")
			}
			divider
			LabeledRow("Payee") {
				Picker("Payee", selection: $editing.draft.payeeId) {
					Text("None").tag(String?.none)
					ForEach(model.names.payees, id: \.id) { payee in
						Text(model.names.payeeLabel(payee, receives: editing.isIncome)).tag(String?.some(payee.id))
					}
				}
				.formPicker()
				.accessibilityIdentifier("billEditor.payee")
			}
			divider
			LabeledRow("Account") {
				Picker("Account", selection: $editing.draft.accountId) {
					Text("None").tag(String?.none)
					ForEach(accounts, id: \.id) { account in
						AccountMenuLabel(name: account.name, shown: identities.shown(forAccount: account.id, name: account.name), account: account.id).tag(String?.some(account.id))
					}
				}
				.formPicker()
				.accessibilityIdentifier("billEditor.account")
			}
			if split.isSplit {
				EmptyView()
			} else if paysLoan {
				divider
				PurposeEnvelopeRows(purpose: principal, title: BillWords.principal)
			} else {
				divider
				LabeledRow("Envelope") {
					Picker("Envelope", selection: envelope) {
						Text(movesMoney ? "None" : EnvelopeWords.uncategorized).tag(EnvelopeChoice.envelope(nil))
						ForEach(model.names.categoryGroups, id: \.id) { group in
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
	private var canPayLoan: Bool { !editing.isIncome && !split.isSplit }
	private var paysLoan: Bool { loans.loan != nil && canPayLoan }

	private var principalProblem: String? { paysLoan && triedToSave && !principal.isAnswered ? BillWords.chooseEnvelope : nil }

	private var loanNote: String? {
		if let loan = loans.loan { return loan.hasPaymentsOutside ? BillWords.staysSpending(loan.name) : nil }
		guard let opened = loans.opened, editing.draft.payeeId != editing.id.flatMap(model.bill)?.draft?.payeeId else { return nil }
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
		}
	}

	private var lineAccounts: [PayeeDetail] {
		SplitTarget.accounts(payees: model.names.payees, accounts: model.names.accounts, besides: editing.draft.accountId)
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
				Task { await split.choose(target, for: line, account: editing.draft.accountId, isIncome: editing.isIncome) }
			}),
			envelope: $line.categoryID, groups: model.names.categoryGroups.filter { !$0.hidden }, accounts: lineAccounts, receives: editing.isIncome,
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
		if let payee = last.payeeId { editing.draft.payeeId = payee }
	}

	/// A range has no one figure to divide until it posts.
	private func divide() async {
		guard split.isSplit else { return }
		let total = amountKind == .between ? nil : await low.peek()
		guard !Task.isCancelled else { return }
		await split.refresh(total: total)
	}

	/// Open accounts, plus the bill's own account if it has since closed.
	private var accounts: [AccountDetail] {
		let open = model.names.openAccounts
		guard let id = editing.draft.accountId, !open.contains(where: { $0.id == id }),
			let current = model.names.accounts.first(where: { $0.id == id })
		else { return open }
		return open + [current]
	}

	// MARK: Money

	private var money: some View {
		GroupedRows {
			LabeledRow(BillWords.direction) {
				Picker(BillWords.direction, selection: $editing.isIncome) {
					Text(BillWords.moneyOut).tag(false)
					Text(BillWords.moneyIn).tag(true)
				}
				.segmentedChoice()
				.accessibilityIdentifier("billEditor.direction")
			}
			divider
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
			LabeledRow("Posting") {
				Picker("Posting", selection: $editing.draft.autoPost) {
					Text("Auto-post").tag(true)
					Text("Confirm first").tag(false)
				}
				.segmentedChoice()
				.accessibilityIdentifier("billEditor.posting")
			}
			if let estimate = linesToRead.warnings["estimate"] {
				divider
				WarningLine(estimate)
					.padding(.horizontal, Spacing.s4)
					.frame(maxWidth: .infinity, minHeight: Size.row, alignment: .leading)
					.accessibilityIdentifier("billEditor.estimate")
			}
		}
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

	/// A payee the core hasn't answered for is asked about again. One that turns out to be a loan
	/// goes on only when Principal has nothing to ask.
	private func knowsLoan() async -> Bool {
		guard canPayLoan, !loans.isRead(editing.draft.payeeId) else { return true }
		await loans.read(payee: editing.draft.payeeId, envelope: editing.draft.categoryId)
		guard loans.isRead(editing.draft.payeeId) else { return false }
		guard paysLoan else { return true }
		if principal.confirmation != nil { isConfirmingPrincipal = true }
		return principal.isAnswered && principal.confirmation == nil
	}

	private var saveTitle: String { editing.isNew ? "Create" : "Save" }
	private var problem: String? { model.editing?.problem ?? low.problem ?? high.problem ?? split.problem ?? counts.problem ?? extraAmounts.problem ?? principalProblem }

	private func save() {
		guard !press.isBusy, !NSEvent.isRepeatClick(), press.lines() != nil else { return }
		triedToSave = true
		guard !paysLoan || principal.isAnswered else { return }
		$press.save(saveTitle, lines: { linesToRead }, why: { problem }, by: write) { _ in }
	}

	private func write(having read: LinesToRead) async -> Bool {
		guard await knowsLoan() else { return false }
		let isRead = [await counts.commitAll(), await extraAmounts.commitAll()]
		guard isRead.allSatisfy(\.self) else { return false }
		guard let lowAmount = await low.commit() else { return false }
		var highAmount = lowAmount
		if amountKind == .between {
			guard let amount = await high.commit() else { return false }
			highAmount = amount
		}
		var saving = editing
		let kind = amountKind
		guard await split.write(to: &saving.draft) else { return false }
		if paysLoan { saving.draft.categoryId = principal.categoryID }
		saving.draft.amount = BillAmount(kind: kind, low: lowAmount, high: highAmount)
		let lines = linesToRead(for: saving, kind)
		guard !lines.hasNew(since: read) else {
			await trackTypedAmount()
			return false
		}
		if let choices = await model.filingChoices(for: saving) { saving.filingChoices = choices }
		guard !lines.stops(read) else { return false }
		let before = saving.id.flatMap(model.bill)
		guard await model.save(saving, principal: paysLoan ? principal : nil) else { return false }
		if let before, before.filing.page != saving.filing.page {
			toasts?.offerUndo(BillWords.moved(before.nameInSentence, to: saving.filing), in: model.workspace)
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
