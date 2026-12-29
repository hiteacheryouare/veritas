import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// How a bill card reads at a glance: the state's tone, icon and word beside
/// its amount, the Budget's money-state recipe, so color is never the only signal.
enum BillLook {
	case missed
	case dueToday
	case due
	case expected
	case paid
	case received
	case stopped
	case stoppedIncome

	init(_ card: BillCard) {
		switch card.status {
		case .missed: self = .missed
		case .due: self = .dueToday
		default: self = card.receives ? .expected : .due
		}
	}

	init(_ card: PaidBillCard) {
		self = card.flow == .out ? .paid : .received
	}

	/// The card's wash: only a bill that needs you now.
	var tone: Tone? {
		switch self {
		case .missed: .danger
		case .dueToday: .warning
		default: nil
		}
	}

	var ink: Color {
		switch self {
		case .missed: Color.tone(.danger, .ink)
		case .dueToday: Color.tone(.warning, .ink)
		case .received: Color(ColorToken.moneyIncome)
		case .paid: Color(ColorToken.moneyAvailable)
		case .due, .expected: Color.textPrimary
		case .stopped: Color.textSecondary
		case .stoppedIncome: Color(ColorToken.moneyIncome)
		}
	}

	var symbol: String? {
		switch self {
		case .missed: VeritasDesign.MoneyTone.overspent.symbol
		case .dueToday: "clock"
		case .expected, .received, .stoppedIncome: VeritasDesign.MoneyTone.income.symbol
		case .paid: VeritasDesign.MoneyTone.available.symbol
		case .due, .stopped: nil
		}
	}

	var word: String? {
		switch self {
		case .missed: "missed"
		case .dueToday: "due today"
		case .due: "due"
		case .expected: "expected"
		case .paid: "paid"
		case .received: "received"
		case .stopped, .stoppedIncome: nil
		}
	}
}

/// A bill's amount with its state: icon, "about", the figures, then the word,
/// all in the state's ink. A bill with no amount reads "Missed, no amount".
/// Figures are never scaled or cut: when the line doesn't fit, the word drops
/// to a second line, and then a range breaks after "to".
struct BillMoney: View {
	let figure: BillFigure
	let look: BillLook
	let format: MoneyFormat
	var size: TextSize = .title
	var quiet = false
	/// An active card's word, which can differ from its look's (BL-6 rule 7).
	var word: String?
	/// False for a row under a title that already says the state.
	var showsState = true

	var body: some View {
		let words = BillWords.figure(figure, format: format)
		let word = showsState ? word ?? look.word : nil
		Group {
			if let figures = words.figures {
				ViewThatFits(in: .horizontal) {
					withSymbol {
						HStack(alignment: .firstTextBaseline, spacing: Spacing.s1) {
							qualifier(words.qualifier)
							figuresText(figures)
							wordText(word)
						}
					}
					withSymbol {
						VStack(alignment: .leading, spacing: Spacing.s0) {
							HStack(alignment: .firstTextBaseline, spacing: Spacing.s1) {
								qualifier(words.qualifier)
								figuresText(figures)
							}
							wordText(word)
						}
					}
					if let ends = BillWords.rangeEnds(figure, format: format) {
						withSymbol {
							VStack(alignment: .leading, spacing: Spacing.s0) {
								HStack(alignment: .firstTextBaseline, spacing: Spacing.s1) {
									qualifier(words.qualifier)
									figuresText(ends.low)
								}
								HStack(alignment: .firstTextBaseline, spacing: Spacing.s1) {
									figuresText(ends.high)
									wordText(word)
								}
							}
						}
					}
				}
			} else if words.note != nil {
				withSymbol {
					Text(BillWords.noAmount(word))
						.font(.text(.body, weight: .medium))
						.fixedSize()
				}
			}
		}
		.foregroundStyle(look.ink)
		.accessibilityElement(children: .combine)
	}

	private func withSymbol(@ViewBuilder _ content: () -> some View) -> some View {
		HStack(alignment: .firstTextBaseline, spacing: Spacing.s1) {
			if showsState, let symbol = look.symbol {
				Image(systemName: symbol)
					.font(.text(.body, weight: .semibold))
					.accessibilityHidden(true)
			}
			content()
		}
	}

	@ViewBuilder private func qualifier(_ qualifier: String?) -> some View {
		if let qualifier {
			Text(qualifier)
				.font(.text(.body))
				.foregroundStyle(.textSecondary)
				.fixedSize()
		}
	}

	private func figuresText(_ figures: String) -> some View {
		Text(figures)
			.font(.figures(size, weight: quiet ? .medium : .semibold))
			.foregroundStyle(quiet ? AnyShapeStyle(.textSecondary) : AnyShapeStyle(look.ink))
			.fixedSize()
	}

	@ViewBuilder private func wordText(_ word: String?) -> some View {
		if let word {
			Text(word)
				.font(.text(.body))
				.fixedSize()
		}
	}
}

/// The name row every bill card starts with: its tile, which changes the icon, its name and its ⋯ menu.
struct BillCardHead<Menu: View>: View {
	let billId: String
	let icon: String?
	let name: String
	let identifier: String
	let model: BillsModel
	/// Only its payment is left, so there's nothing to change.
	var isDeleted = false
	@ViewBuilder let menu: () -> Menu

	var body: some View {
		HStack(spacing: Spacing.s2) {
			if !isDeleted, !model.isReadOnly {
				IconTileButton(icon: model.icon(billId, stored: icon), name: name, identifier: "\(identifier).icon") { model.pickingIcon = billId }
			} else {
				IconTile(icon: model.icon(billId, stored: icon), name: name)
			}
			Text(name)
				.font(.text(.heading, weight: .semibold))
				.lineLimit(2)
				.help(name)
				.frame(maxWidth: .infinity, alignment: .leading)
			if !isDeleted {
				MoreMenu("More for \(name)", identifier: "\(identifier).more") { menu() }
					.labelStyle(.iconOnly)
					.fixedSize()
					.amendsBill(from: identifier, in: model)
			}
		}
	}
}

/// What every schedule's ⋯ ends with, on both pages and whatever its state: its icon, where it's filed, and Delete….
struct BillFilingMenu: View {
	let billId: String
	let filing: BillFiling
	let allowed: [BillFiling]
	let model: BillsModel
	@Environment(ToastCenter.self) private var toasts: ToastCenter?

	var body: some View {
		Button(IconWords.change) { model.pickingIcon = billId }
		Picker(BillWords.fileAs, selection: Binding(get: { filing }, set: { file($0) })) {
			ForEach(allowed, id: \.self) { Text(BillWords.filing($0)).tag($0) }
		}
		.pickerStyle(.menu)
		Divider()
		Button(BillWords.deleteEllipsis, role: .destructive) { model.askToDelete(billId) }
	}

	private func file(_ chosen: BillFiling) {
		guard chosen != filing else { return }
		let name = model.bill(billId)?.nameInSentence ?? BillWords.unnamedInSentence(filing)
		Task {
			var step: Int?
			if await model.file(billId, as: chosen, saved: { step = $0 }) {
				toasts?.offerUndo(BillWords.moved(name, to: chosen), in: model.workspace, step: step)
			}
		}
	}
}

/// An active bill's ⋯ and context menu.
struct BillActiveMenu: View {
	let card: BillCard
	let model: BillsModel
	/// The card or row whose ⋯ this is, where a date's amount is changed.
	let source: String
	@Binding var paying: BillCard?
	@Environment(ToastCenter.self) private var toasts: ToastCenter?

	private var bill: BillSummary? { model.bill(card.billId) }
	private var isScheduled: Bool { card.filing == .scheduled }

	var body: some View {
		Group {
			if isScheduled, let bill, bill.draft != nil {
				Button("Edit…") { Task { await model.edit(bill) } }
				Divider()
			}
			if card.wait != .paidOff {
				Button(BillWords.markPaidEllipsis(isIncome: card.receives)) { paying = card }
			}
			if card.canSkip {
				Button(BillWords.skip(card)) { Task { await model.skip(card) } }
			}
			if card.status == .upcoming, card.wait != .paidOff, let amount = card.postsAmount {
				BillAmountButton(source: source, billId: card.billId, name: card.shownName, date: card.date, amount: abs(amount), model: model)
			}
			if card.posts {
				if card.date != model.today {
					Button(BillWords.postFor(card.date)) { post(datedToday: false) }
				}
				Button(BillWords.postToday) { post(datedToday: true) }
			}
			Divider()
			if !isScheduled, let bill, bill.draft != nil {
				Button("Edit…") { Task { await model.edit(bill) } }
			}
			Button("Pause") { Task { await model.pause(card.billId) } }
			Button("End") { Task { await model.endOfferingUndo(card.billId, toasts: toasts) } }
			Divider()
			BillFilingMenu(billId: card.billId, filing: card.filing, allowed: card.allowedFilings, model: model)
		}
		.disabled(model.isReadOnly)
	}

	private func post(datedToday: Bool) {
		Task { await model.postOfferingUndo(card, datedToday: datedToday, toasts: toasts) }
	}
}

/// "Change Amount for Feb 20…", for one date still to come (LN-5.9).
struct BillAmountButton: View {
	let source: String
	let billId: String
	let name: String
	let date: String
	let amount: Int64
	let model: BillsModel

	var body: some View {
		Button(BillWords.changeAmount(for: date)) {
			model.amending = .init(source: source, billId: billId, name: name, date: date, amount: amount)
		}
	}
}

extension BillCard {
	/// A date paid in part, or one that waits for the person, never posts on its own.
	var posts: Bool { partPaid == nil && wait == nil }
	var postsItself: Bool { autoPost && status == .upcoming && posts }
}

/// An active bill's card in Needs you or Coming up (BL-6 rule 7). Missed and
/// due-today cards sit on their tone's wash.
struct BillCardView: View {
	let card: BillCard
	let model: BillsModel
	let showsDetails: Bool
	let isSelected: Bool
	@Binding var paying: BillCard?

	private var look: BillLook { BillLook(card) }
	private var bill: BillSummary? { model.bill(card.billId) }
	private var canEdit: Bool { bill?.draft != nil && !model.isReadOnly }
	private var id: String { "bill.\(card.billId)" }
	@Environment(ToastCenter.self) private var toasts: ToastCenter?
	private var isPaying: Binding<Bool> {
		Binding(get: { paying?.billId == card.billId && paying?.divides == false }, set: { if !$0, paying?.billId == card.billId { paying = nil } })
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s1) {
			BillCardHead(billId: card.billId, icon: card.icon, name: card.shownName, identifier: id, model: model) { menu }
			BillMoney(figure: card.amount, look: look, format: model.format, word: BillWords.cardWord(card))
				.padding(.top, Spacing.s1)
				.reportsFrame("\(id).amount")
			Text(BillWords.cardDate(card, today: model.today))
				.font(.figures(.body))
				.foregroundStyle(.textSecondary)
			if let later = BillWords.laterDates(card, today: model.today) {
				caption(later)
			}
			if let note = BillWords.note(card, today: model.today, format: model.format) {
				caption(note)
			}
			if card.flow == .move {
				caption(BillWords.notInLeftToPay)
			}
			if showsDetails, let bill {
				BillDetailsLine(bill: bill, model: model)
			}
			if let problem = model.cardProblem(for: card.billId), !isPaying.wrappedValue {
				ProblemNote(text: problem)
					.accessibilityIdentifier("\(id).problem")
			}
			Spacer(minLength: Spacing.s2)
			foot
		}
		.padding(Spacing.s4)
		.frame(maxWidth: .infinity, minHeight: BillCardView.minHeight, maxHeight: .infinity, alignment: .topLeading)
		.cardSurface(tone: look.tone)
		.reportsFrame("\(id).card")
		.overlay {
			RoundedRectangle(cornerRadius: Radius.section).strokeBorder(Color.focusRing, lineWidth: 2).opacity(isSelected ? 1 : 0)
		}
		.motion(.fast, value: isSelected)
		.contentShape(.rect)
		.onTapGesture { if canEdit, let bill { Task { await model.edit(bill) } } }
		.contextMenu { menu }
		.accessibilityElement(children: .contain)
		.accessibilityLabel(accessibilityText)
		.accessibilityAddTraits(isSelected ? .isSelected : [])
		.accessibilityIdentifier(id)
	}

	static let minHeight: CGFloat = 156

	private func caption(_ text: String) -> some View {
		Text(text)
			.font(.text(.caption))
			.foregroundStyle(.textSecondary)
			.fixedSize(horizontal: false, vertical: true)
	}

	@ViewBuilder private var foot: some View {
		HStack(spacing: Spacing.s2) {
			if card.wait == .paidOff {
				Button(BillWords.endBill) { if !NSEvent.isRepeatClick() { Task { await model.endOfferingUndo(card.billId, toasts: toasts) } } }
					.buttonStyle(.ghost)
					.controlSize(.small)
					.fixedSize()
					.disabled(model.isReadOnly)
					.padding(.leading, -Spacing.s2)
					.accessibilityIdentifier("\(id).end")
			} else if card.postsItself {
				AutoPostsLabel()
			} else {
				Button(BillWords.markPaidEllipsis(isIncome: card.receives)) { paying = card }
					.buttonStyle(.ghost)
					.controlSize(.small)
					.fixedSize()
					.reportsFrame("\(id).markPaid")
					.disabled(model.isReadOnly)
					.padding(.leading, -Spacing.s2)
					.accessibilityIdentifier("\(id).markPaid")
			}
		}
		.frame(minHeight: Size.controlSmall)
		.veritasPopover(isPresented: isPaying, arrowEdge: .bottom) {
			BillPayPopover(card: paying ?? card, model: model) { isPaying.wrappedValue = false }
		}
	}

	private var menu: some View {
		BillActiveMenu(card: card, model: model, source: id, paying: $paying)
	}

	private var accessibilityText: String { Self.spoken(card, model: model) }

	static func spoken(_ card: BillCard, model: BillsModel) -> String {
		let money = BillWords.cardSpoken(card.amount, state: BillWords.cardWord(card), format: model.format)
		let postsItself = card.postsItself ? BillWords.addsItself : nil
		return [card.shownName, money, BillWords.cardDate(card, today: model.today), BillWords.laterDates(card, today: model.today), BillWords.note(card, today: model.today, format: model.format), card.flow == .move ? BillWords.notInLeftToPay : nil, postsItself]
			.compactMap(\.self).joined(separator: ", ")
	}
}

/// An upcoming auto-post card's foot, in place of Mark Paid….
struct AutoPostsLabel: View {
	var body: some View {
		Label(BillWords.addsItself, systemImage: "bolt")
			.font(.text(.caption))
			.foregroundStyle(.textSecondary)
			.labelStyle(.titleAndIcon)
			.frame(minHeight: Size.controlSmall)
	}
}

/// "Checking → Car loan · Monthly": the route and repeat, when Show Accounts is on.
struct BillDetailsLine: View {
	let bill: BillSummary
	let model: BillsModel

	var body: some View {
		let line = [model.route(bill), bill.draft.map { BillWords.short($0.date) }].compactMap(\.self).joined(separator: " · ")
		Text(line)
			.font(.text(.caption))
			.foregroundStyle(.textSecondary)
			.lineLimit(1)
			.truncationMode(.middle)
			.help(line)
	}
}

/// A bill's money that moved this month (BL-6 rule 6): quiet, with what
/// became of the bill underneath.
struct PaidCardView: View {
	let card: PaidBillCard
	let model: BillsModel

	private var bill: BillSummary? { model.bill(card.billId) }
	private var id: String { "paid.\(card.billId)" }

	var body: some View {
		let look = BillLook(card)
		VStack(alignment: .leading, spacing: Spacing.s1) {
			BillCardHead(billId: card.billId, icon: card.icon, name: card.shownName, identifier: id, model: model, isDeleted: bill == nil) { menu }
			BillMoney(figure: BillFigure(low: card.amount, high: card.amount, about: false, noAmountCount: 0), look: look, format: model.format, quiet: true)
				.padding(.top, Spacing.s1)
			Text(BillWords.paidDate(card, today: model.today))
				.font(.figures(.body))
				.foregroundStyle(.textSecondary)
			if let problem = model.filingProblem(for: card.billId) {
				ProblemNote(text: problem)
					.accessibilityIdentifier("\(id).problem")
			}
			Spacer(minLength: Spacing.s2)
			if let foot = BillWords.paidFoot(card, today: model.today, format: model.format) {
				Text(foot)
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
					.frame(minHeight: Size.controlSmall)
			}
		}
		.padding(Spacing.s4)
		.frame(maxWidth: .infinity, minHeight: BillCardView.minHeight, maxHeight: .infinity, alignment: .topLeading)
		.cardSurface()
		.reportsFrame("\(id).card")
		.contentShape(.rect)
		.onTapGesture { if let bill, bill.draft != nil, !model.isReadOnly { Task { await model.edit(bill) } } }
		.contextMenu { menu }
		.accessibilityElement(children: .contain)
		.accessibilityLabel([card.shownName, "\(model.format.amount(card.amount)) \(look.word ?? "")", BillWords.paidDate(card, today: model.today), BillWords.paidFoot(card, today: model.today, format: model.format)].compactMap(\.self).joined(separator: ", "))
		.accessibilityIdentifier(id)
	}

	@ViewBuilder private var menu: some View {
		if let bill {
			Group {
				if bill.draft != nil {
					Button("Edit…") { Task { await model.edit(bill) } }
				}
				BillFilingMenu(billId: bill.id, filing: bill.filing, allowed: bill.allowedFilings, model: model)
			}
			.disabled(model.isReadOnly)
		}
	}
}

/// A paused or ended bill, or one with no date to come: its stated amount, quiet, how it ended, and Resume.
struct StoppedBillCard: View {
	let bill: BillSummary
	let model: BillsModel

	private var name: String { bill.shownName }
	private var note: String? {
		if bill.isEnded { return BillWords.finish(bill, format: model.format, today: model.today) }
		return bill.state == .active ? BillWords.noDate : bill.draft.map { BillWords.short($0.date) }
	}
	private var canEdit: Bool { bill.draft != nil && !model.isReadOnly }
	private var amount: BillAmount? { bill.draft?.amount ?? bill.scheduledAmount.map { .exact(amount: $0) } }
	private var id: String { "bill.\(bill.id)" }

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s1) {
			BillCardHead(billId: bill.id, icon: bill.icon, name: name, identifier: id, model: model) { menu }
			if let amount {
				BillMoney(figure: BillFigure(stated: amount), look: bill.isIncome ? .stoppedIncome : .stopped, format: model.format, quiet: true)
					.padding(.top, Spacing.s1)
			}
			if let note {
				Text(note)
					.font(.figures(.body))
					.foregroundStyle(.textSecondary)
					.fixedSize(horizontal: false, vertical: true)
			}
			if let problem = model.problem(for: bill.id) {
				ProblemNote(text: problem)
					.accessibilityIdentifier("\(id).problem")
			}
			Spacer(minLength: Spacing.s2)
			if bill.canResume {
				Button("Resume") { if !NSEvent.isRepeatClick() { Task { await model.resume(bill.id) } } }
					.buttonStyle(.ghost)
					.controlSize(.small)
					.fixedSize()
					.disabled(model.isReadOnly)
					.padding(.leading, -Spacing.s2)
					.accessibilityIdentifier("\(id).resume")
					.frame(minHeight: Size.controlSmall)
			}
		}
		.padding(Spacing.s4)
		.frame(maxWidth: .infinity, minHeight: BillCardView.minHeight - Spacing.s6, maxHeight: .infinity, alignment: .topLeading)
		.cardSurface()
		.reportsFrame("\(id).card")
		.contentShape(.rect)
		.onTapGesture { if canEdit { Task { await model.edit(bill) } } }
		.contextMenu { menu }
		.accessibilityElement(children: .contain)
		.accessibilityLabel(accessibilityText)
		.accessibilityAddTraits(canEdit ? .isButton : [])
		.accessibilityIdentifier(id)
	}

	private var menu: some View { BillStoppedMenu(bill: bill, model: model) }

	private var accessibilityText: String {
		let amountWords = amount.map { BillWords.amountSpoken($0, isIncome: bill.isIncome, format: model.format) }
		return [name, amountWords, note, bill.isEnded ? nil : BillWords.state(bill.state)].compactMap(\.self).joined(separator: ", ")
	}
}

extension BillSummary {
	/// Paused or ended, with dates we can read to start again from.
	var canResume: Bool { state != .active && readOnlyReason != .missingRule && readOnlyReason != .unreadableRule }
}

struct BillStoppedMenu: View {
	let bill: BillSummary
	let model: BillsModel

	var body: some View {
		Group {
			if bill.draft != nil {
				Button("Edit…") { Task { await model.edit(bill) } }
			}
			if bill.canResume {
				Button("Resume") { Task { await model.resume(bill.id) } }
			}
			BillFilingMenu(billId: bill.id, filing: bill.filing, allowed: bill.allowedFilings, model: model)
		}
		.disabled(model.isReadOnly)
	}
}

/// The three figures (BL-6): Left to pay, Paid in the month, Still coming in.
/// Never netted, so there is no fourth. Under each, the part whose cards are on Automations (BL-7 rule 10).
struct BillsSummary: View {
	let overview: BillsOverview
	let format: MoneyFormat
	let openAutomations: () -> Void

	var body: some View {
		PageSummary(BillWords.summary, .even([
			figure("bills.leftToPay", BillWords.leftToPay(through: overview.through), overview.leftToPay, scheduled: BillWords.scheduledInLeft(overview.leftScheduled, format: format)),
			figure("bills.paid", BillWords.paidIn(month: overview.month), BillFigure(low: overview.paid, high: overview.paid, about: false, noAmountCount: 0), scheduled: BillWords.scheduledInPaid(overview.paidScheduled, format: format)),
			figure("bills.comingIn", BillWords.comingIn(through: overview.through), overview.comingIn, scheduled: BillWords.scheduledInComing(overview.comingInScheduled, format: format), color: overview.comingIn.high == 0 ? .textPrimary : .moneyIncome)
		]))
	}

	private func figure(_ id: String, _ label: String, _ figure: BillFigure, scheduled: String?, color: Color = .textPrimary) -> SummaryFigure {
		let words = BillWords.figure(figure, format: format)
		let ends = BillWords.rangeEnds(figure, format: format)
		return SummaryFigure(
			id: id, label: label,
			value: words.figures.map { .figure($0, qualifier: words.qualifier, lines: ends.map { [$0.low, $0.high] } ?? []) } ?? .none(words.note ?? ""),
			note: words.figures == nil ? nil : words.note,
			color: color,
			noteLink: scheduled.map { ($0, openAutomations) }
		)
	}
}
