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
	case addsItself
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

	init(_ item: UpcomingBill) {
		switch item.status {
		case .missed: self = .missed
		case .due: self = .dueToday
		default:
			self = item.receives ? .expected : item.autoPost ? .addsItself : .due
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
		case .expected, .received: Color(ColorToken.moneyIncome)
		case .paid: Color(ColorToken.moneyAvailable)
		case .due, .addsItself: Color.textPrimary
		case .stopped: Color.textSecondary
		case .stoppedIncome: Color(ColorToken.moneyIncome)
		}
	}

	var symbol: String? {
		switch self {
		case .missed: VeritasDesign.MoneyTone.overspent.symbol
		case .dueToday: "clock"
		case .addsItself: "bolt"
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
		case .addsItself: BillWords.addsItself.lowercased()
		case .expected: "expected"
		case .paid: "paid"
		case .received: "received"
		case .stopped, .stoppedIncome: nil
		}
	}
}

extension BillCard {
	var shownName: String { name ?? payeeName ?? "Unnamed bill" }
}

extension PaidBillCard {
	var shownName: String { name ?? payeeName ?? "Unnamed bill" }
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

	var body: some View {
		let words = BillWords.figure(figure, format: format)
		let word = word ?? look.word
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
			if let symbol = look.symbol {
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

/// The name row every bill card starts with: its icon, its name and its ⋯ menu.
struct BillCardHead<Menu: View>: View {
	let icon: String?
	let name: String
	let menuIdentifier: String
	@ViewBuilder let menu: () -> Menu

	var body: some View {
		HStack(spacing: Spacing.s2) {
			if let icon = GoalIcon(icon) {
				GoalIconView(icon: icon, size: 14)
			}
			Text(name)
				.font(.text(.heading, weight: .semibold))
				.lineLimit(2)
				.frame(maxWidth: .infinity, alignment: .leading)
			MoreMenu("More for \(name)", identifier: menuIdentifier) { menu() }
				.labelStyle(.iconOnly)
				.fixedSize()
		}
	}
}

/// An active bill's card in Needs you or Coming up (BL-6 rule 7). Missed and
/// due-today cards sit on their tone's wash.
struct BillCardView: View {
	let card: BillCard
	let model: BillsModel
	let showsDetails: Bool
	let isSelected: Bool
	@Binding var paying: String?
	@Environment(ToastCenter.self) private var toasts: ToastCenter?
	@State private var confirmsPostToday = false

	private var look: BillLook { BillLook(card) }
	private var bill: BillSummary? { model.bill(card.billId) }
	private var canEdit: Bool { bill?.draft != nil && !model.isReadOnly }
	private var id: String { "bill.\(card.billId)" }
	private var isPaying: Binding<Bool> {
		Binding(get: { paying == card.billId }, set: { if !$0, paying == card.billId { paying = nil } })
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s1) {
			BillCardHead(icon: card.icon, name: card.shownName, menuIdentifier: "\(id).more") { menu }
			BillMoney(figure: card.amount, look: look, format: model.format, word: BillWords.cardWord(card))
				.padding(.top, Spacing.s1)
				.reportsFrame("\(id).amount")
			Text(BillWords.cardDate(card, today: model.today))
				.font(.figures(.body))
				.foregroundStyle(.textSecondary)
			if let later = BillWords.laterDates(card, today: model.today) {
				Text(later)
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
			}
			if showsDetails, let bill {
				BillDetailsLine(bill: bill, model: model)
			}
			if let problem = model.problem(for: card.billId), !isPaying.wrappedValue {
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
		.takeoverConfirm(BillWords.postTodayConfirm(card.date, isIncome: card.receives), isPresented: $confirmsPostToday) {
			ConfirmButton("Post Today") { Task { await model.postNow(card.billId, datedToday: true) } }
		}
	}

	static let minHeight: CGFloat = 156

	@ViewBuilder private var foot: some View {
		HStack(spacing: Spacing.s2) {
			if card.autoPost, card.status == .upcoming {
				Label(BillWords.addsItself, systemImage: "bolt")
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
					.labelStyle(.titleAndIcon)
			} else {
				Button(BillWords.markPaidEllipsis(isIncome: card.receives)) { paying = card.billId }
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
			BillPayPopover(card: card, model: model) { paying = nil }
		}
	}

	@ViewBuilder private var menu: some View {
		Group {
			Button(BillWords.markPaidEllipsis(isIncome: card.receives)) { paying = card.billId }
			if card.canSkip {
				Button("Skip") { Task { await model.skip(card.billId) } }
			}
			if let date = card.postsFor, date != model.today {
				Button(BillWords.postFor(date)) { Task { await model.postNow(card.billId, datedToday: false) } }
			}
			Button("Post Today") {
				if card.paidTodayCounts {
					Task { await model.postNow(card.billId, datedToday: true) }
				} else {
					confirmsPostToday = true
				}
			}
			Divider()
			if canEdit, let bill {
				Button("Edit…") { Task { await model.edit(bill) } }
			}
			Button("Pause") { Task { await model.pause(card.billId) } }
			Button("End") { Task { await model.endOfferingUndo(card.billId, toasts: toasts) } }
		}
		.disabled(model.isReadOnly)
	}

	private var accessibilityText: String {
		let money = BillWords.cardSpoken(card.amount, state: BillWords.cardWord(card), format: model.format)
		let postsItself = card.autoPost && card.status == .upcoming ? BillWords.addsItself : nil
		return [card.shownName, money, BillWords.cardDate(card, today: model.today), BillWords.laterDates(card, today: model.today), postsItself]
			.compactMap(\.self).joined(separator: ", ")
	}
}

/// "Checking → Car loan · Monthly": the route and repeat, when Show Accounts is on.
struct BillDetailsLine: View {
	let bill: BillSummary
	let model: BillsModel

	var body: some View {
		let parts = [model.route(bill), bill.draft.map { BillWords.short($0.date) }].compactMap(\.self)
		Text(parts.joined(separator: " · "))
			.font(.text(.caption))
			.foregroundStyle(.textSecondary)
			.lineLimit(1)
			.truncationMode(.middle)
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
			BillCardHead(icon: card.icon, name: card.shownName, menuIdentifier: "\(id).more") { menu }
			BillMoney(figure: BillFigure(low: card.amount, high: card.amount, about: false, noAmountCount: 0), look: look, format: model.format, quiet: true)
				.padding(.top, Spacing.s1)
			Text(BillWords.paidDate(card, today: model.today))
				.font(.figures(.body))
				.foregroundStyle(.textSecondary)
			Spacer(minLength: Spacing.s2)
			if let foot = BillWords.paidFoot(card, today: model.today) {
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
		.accessibilityElement(children: .contain)
		.accessibilityLabel([card.shownName, "\(model.format.amount(card.amount)) \(look.word ?? "")", BillWords.paidDate(card, today: model.today), BillWords.paidFoot(card, today: model.today)].compactMap(\.self).joined(separator: ", "))
		.accessibilityIdentifier(id)
	}

	@ViewBuilder private var menu: some View {
		if let bill, bill.draft != nil {
			Button("Edit…") { Task { await model.edit(bill) } }
				.disabled(model.isReadOnly)
		}
	}
}

/// A paused or ended bill: its stated amount, quiet, and Resume.
struct StoppedBillCard: View {
	let bill: BillSummary
	let model: BillsModel
	@Environment(ToastCenter.self) private var toasts: ToastCenter?

	private var name: String { bill.displayName ?? bill.name ?? bill.payeeName ?? "Unnamed bill" }
	private var canEdit: Bool { bill.draft != nil && !model.isReadOnly }
	private var amount: BillAmount? { bill.draft?.amount ?? bill.scheduledAmount.map { .exact(amount: $0) } }
	private var id: String { "bill.\(bill.id)" }

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s1) {
			BillCardHead(icon: bill.icon, name: name, menuIdentifier: "\(id).more") { menu }
			if let amount {
				BillMoney(figure: BillFigure(stated: amount), look: bill.isIncome ? .stoppedIncome : .stopped, format: model.format, quiet: true)
					.padding(.top, Spacing.s1)
			}
			if let repeats = bill.draft.map({ BillWords.short($0.date) }) {
				Text(repeats)
					.foregroundStyle(.textSecondary)
			}
			Spacer(minLength: Spacing.s2)
			Button("Resume") { Task { await model.resume(bill.id) } }
				.buttonStyle(.ghost)
				.controlSize(.small)
				.fixedSize()
				.disabled(model.isReadOnly)
				.padding(.leading, -Spacing.s2)
				.accessibilityIdentifier("\(id).resume")
				.frame(minHeight: Size.controlSmall)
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

	@ViewBuilder private var menu: some View {
		if canEdit {
			Button("Edit…") { Task { await model.edit(bill) } }
		}
		Button("Resume") { Task { await model.resume(bill.id) } }
			.disabled(model.isReadOnly)
	}

	private var accessibilityText: String {
		let amountWords = amount.map { BillWords.amountSpoken($0, isIncome: bill.isIncome, format: model.format) }
		return [name, amountWords, bill.draft.map { BillWords.short($0.date) }, BillWords.state(bill.state)].compactMap(\.self).joined(separator: ", ")
	}
}

/// The three figures (BL-6): Left to pay, Paid in the month, Still coming in.
/// Never netted, so there is no fourth.
struct BillsSummary: View {
	let overview: BillsOverview
	let format: MoneyFormat

	var body: some View {
		HStack(alignment: .top, spacing: 0) {
			column(BillWords.leftToPay(through: overview.through), figure: overview.leftToPay, id: "bills.leftToPay")
			Divider()
			column(BillWords.paidIn(month: overview.month), figure: BillFigure(low: overview.paid, high: overview.paid, about: false, noAmountCount: 0), id: "bills.paid")
			Divider()
			column(BillWords.comingIn(through: overview.through), figure: overview.comingIn, id: "bills.comingIn", ink: Color(ColorToken.moneyIncome))
		}
		.padding(.vertical, Spacing.s4)
		.fixedSize(horizontal: false, vertical: true)
		.cardSurface()
	}

	private func column(_ label: String, figure: BillFigure, id: String, ink: Color? = nil) -> some View {
		let words = BillWords.figure(figure, format: format)
		return VStack(alignment: .leading, spacing: Spacing.s0) {
			Text(label)
				.foregroundStyle(.textSecondary)
				.lineLimit(1)
			if let figures = words.figures {
				ViewThatFits(in: .horizontal) {
					HStack(alignment: .firstTextBaseline, spacing: Spacing.s1) {
						summaryQualifier(words.qualifier)
						summaryFigures(figures, ink: ink)
					}
					if let ends = BillWords.rangeEnds(figure, format: format) {
						VStack(alignment: .leading, spacing: Spacing.s0) {
							HStack(alignment: .firstTextBaseline, spacing: Spacing.s1) {
								summaryQualifier(words.qualifier)
								summaryFigures(ends.low, ink: ink)
							}
							summaryFigures(ends.high, ink: ink)
						}
					}
				}
				.reportsFrame("\(id).figure")
			} else {
				Text(words.note ?? "")
					.font(.text(.heading, weight: .semibold))
					.foregroundStyle(ink ?? Color.textPrimary)
			}
			if words.figures != nil, let note = words.note {
				Text(note)
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
			}
		}
		.font(.text(.body))
		.padding(.horizontal, Spacing.s4)
		.frame(maxWidth: .infinity, alignment: .leading)
		.reportsFrame(id)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(label)
		.accessibilityValue(BillWords.spoken(figure, format: format))
		.accessibilityIdentifier(id)
	}

	@ViewBuilder private func summaryQualifier(_ qualifier: String?) -> some View {
		if let qualifier {
			Text(qualifier)
				.foregroundStyle(.textSecondary)
				.fixedSize()
		}
	}

	private func summaryFigures(_ figures: String, ink: Color?) -> some View {
		Text(figures)
			.font(.figures(.title, weight: .semibold))
			.foregroundStyle(ink ?? Color.textPrimary)
			.fixedSize()
	}
}
