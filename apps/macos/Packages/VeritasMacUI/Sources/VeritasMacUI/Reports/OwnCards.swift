import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// One of Veritas's own cards on the dashboard (docs/finance/report-cards.md,
/// design/layouts.md §17). The core sends every figure and which lines apply;
/// this draws them. Without a desk, as in the gallery, nothing is a button.
struct OwnCardBody: View {
	let card: DashboardCard
	let format: MoneyFormat
	var desk: CardDesk?
	/// Opens the card's report, where "and 1 more" shows every line.
	var openReport: (() -> Void)?

	/// 28 from five columns wide, else 20.
	private var leadSize: TextSize { card.width >= 5 ? .headline : .title }

	var body: some View {
		switch card.content {
		case .moneyWent(let went): moneyWent(went)
		case .netProfit(let profit): netProfit(profit)
		case .debtPaydown(let debt): debtPaydown(debt)
		case .billsMonth(let bills): billsMonth(bills)
		case .goalsProgress(let goals): goalsProgress(goals)
		default: EmptyView()
		}
	}

	private var today: String { WorkspaceModel.today() }

	/// RC-2.8: a budget with no transactions can take them from a file, too.
	private func importing(_ isEmptyBudget: Bool) -> (() -> Void)? {
		guard isEmptyBudget, desk?.workspace.canImportAppCsv != false else { return nil }
		return { desk?.workspace.isAppCsvPickerShown = true }
	}

	// MARK: Where your money went

	@ViewBuilder private func moneyWent(_ card: MoneyWentCard) -> some View {
		if card.empty {
			let empty = ReportCardWords.empty(card)
			CardEmpty(text: empty.text, action: empty.action, importing: importing(card.noTransactions)) { desk?.workspace.sheet = .addTransaction }
		} else {
			let parts = MoneyPart.all(card, desk: desk)
			let lines = CardNote.all(card, desk: desk, format: format)
			CardFit { density in
				CardLead(amount: card.total.amount, spokenLabel: ReportCardWords.total, size: leadSize, format: format, action: desk?.opening(ReportCardWords.total, card.total.count, card.drill(.total)))
				if density.showsDates { CardDatesLine(dates: card.dates, change: card.change, format: format, compared: desk?.opening(ReportCardWords.total, card.change, .total)) }
				if density.showsChart { PartsBar(parts: parts) }
				VStack(spacing: Spacing.s1) {
					ForEach(parts) { part in
						PartRow(part: part, format: format)
					}
				}
				if density.showsDates {
					VStack(alignment: .leading, spacing: 0) {
						Spacer(minLength: 0).frame(maxHeight: Spacing.s7)
						CardNotes(notes: lines, shown: density.lines, more: openReport)
					}
				}
			}
		}
	}

	// MARK: Net profit

	@ViewBuilder private func netProfit(_ card: NetProfitCard) -> some View {
		if card.empty {
			let empty = ReportCardWords.empty(card)
			CardEmpty(text: empty.text, action: empty.action, importing: importing(card.noTransactions)) { desk?.workspace.sheet = .addTransaction }
		} else {
			let lines = CardNote.all(card, desk: desk, format: format)
			CardFit { density in
				CardLead(amount: card.netProfit.amount, spokenLabel: ReportCardWords.netProfit, size: leadSize, format: format, action: desk?.opening(ReportCardWords.netProfit, card.netProfit.count, card.drill(.netProfit)))
				if density.showsDates { CardDatesLine(dates: card.dates, change: card.change, format: format, judged: true, compared: desk?.opening(ReportCardWords.netProfit, card.change, .netProfit)) }
				IncomeAndExpenses(card: card, format: format, showsBars: density.showsChart, desk: desk)
				if density.showsDates {
					VStack(alignment: .leading, spacing: 0) {
						Spacer(minLength: 0).frame(maxHeight: Spacing.s7)
						CardNotes(notes: lines, shown: density.lines, more: openReport)
					}
				}
			}
		}
	}

	// MARK: Debt paydown

	@ViewBuilder private func debtPaydown(_ card: DebtPaydownCard) -> some View {
		if card.empty {
			CardEmpty(text: ReportCardWords.noLoans.text, action: ReportCardWords.noLoans.action) { desk?.isAddingLoan = true }
		} else {
			let lines = CardNote.all(card, desk: desk, format: format)
			CardFit { density in
				ViewThatFits(in: .horizontal) {
					HStack(alignment: .top, spacing: Spacing.s4) {
						paydownLead(card).fixedSize(horizontal: true, vertical: false)
						Spacer(minLength: 0)
						CardSecondary(label: ReportCardWords.owed, value: format.amount(card.owed), notes: owedNotes(card))
					}
					VStack(alignment: .leading, spacing: Spacing.s2) {
						paydownLead(card)
						CardSecondary(label: ReportCardWords.owed, value: format.amount(card.owed), notes: owedNotes(card))
					}
				}
				if density.showsChart {
					VStack(spacing: Spacing.s1) {
						ForEach(card.accounts.prefix(Int(card.accountsShown)), id: \.accountId) { loan in
							LoanRow(loan: loan, format: format, drill: card.drill(.debtTo(accountId: loan.accountId)), desk: desk)
						}
						if let rest = card.rest {
							FigureRow(title: ReportCardWords.otherAccounts(card.accounts.count - Int(card.accountsShown)), amount: rest.amount, format: format, action: desk?.opening(ReportCardWords.debtPaydown, rest.count, card.drill(.debtToOthers)))
						}
					}
				}
				if density.showsDates {
					VStack(alignment: .leading, spacing: 0) {
						Spacer(minLength: 0).frame(maxHeight: Spacing.s7)
						CardNotes(notes: lines, shown: density.lines, more: openReport)
					}
				}
			}
		}
	}

	private func paydownLead(_ card: DebtPaydownCard) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			CardLead(amount: card.paydown.amount, spokenLabel: ReportCardWords.debtPaydown, size: leadSize, format: format, action: desk?.opening(ReportCardWords.debtPaydown, card.paydown.count, card.drill(.debtPaydown)))
			CardDatesLine(dates: card.dates, change: card.change, format: format, compared: desk?.opening(ReportCardWords.debtPaydown, card.change, .debtPaydown))
			if let added = ReportCardWords.addedInterest(card.addedInterest.amount, format: format) {
				Text(added)
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
					.accessibilityIdentifier("ownCard.addedInterest")
			}
		}
	}

	private func owedNotes(_ card: DebtPaydownCard) -> [String] { ReportCardWords.owedNotes(card, format: format) }

	// MARK: Bills this month

	@ViewBuilder private func billsMonth(_ card: BillsMonthCard) -> some View {
		if card.empty {
			CardEmpty(text: ReportCardWords.noBills.text, action: ReportCardWords.noBills.action) { desk?.workspace.perform(.newBill) }
		} else {
			ViewThatFits(in: .vertical) {
				bills(card, showsNext: true)
				bills(card, showsNext: false)
			}
		}
	}

	private func bills(_ card: BillsMonthCard, showsNext: Bool) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			ViewThatFits(in: .horizontal) {
				HStack(alignment: .top, spacing: Spacing.s5) {
					leftToPay(card)
					Spacer(minLength: 0)
					CardSecondary(label: BillWords.paidIn(month: card.month), value: format.amount(card.paid))
				}
				VStack(alignment: .leading, spacing: Spacing.s2) {
					leftToPay(card)
					CardSecondary(label: BillWords.paidIn(month: card.month), value: format.amount(card.paid))
				}
			}
			if card.missedCount > 0 {
				Label(ReportCardWords.missed(card.missedCount), systemImage: "exclamationmark.circle")
					.foregroundStyle(Color.tone(.danger, .ink))
					.accessibilityIdentifier("ownCard.missed")
			}
			if showsNext, let next = card.next {
				Divider().overlay(Color.edgeGrouped)
				VStack(alignment: .leading, spacing: Spacing.s1) {
					Text(ReportCardWords.nextBill).font(.text(.caption)).foregroundStyle(.textSecondary)
					NextBillRow(bill: next, format: format, today: today)
				}
			}
		}
		.font(.text(.body))
	}

	private func leftToPay(_ card: BillsMonthCard) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s0) {
			Text(BillWords.leftToPay(through: card.through)).foregroundStyle(.textSecondary)
			BillAmountText(figure: card.leftToPay, size: leadSize, format: format)
		}
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(BillWords.leftToPay(through: card.through))
		.accessibilityValue(BillWords.spoken(card.leftToPay, format: format))
		.accessibilityAddTraits(.isStaticText)
		.accessibilityIdentifier("ownCard.leftToPay")
	}

	// MARK: Goals progress

	@ViewBuilder private func goalsProgress(_ progress: GoalsProgressCard) -> some View {
		if progress.goals.isEmpty {
			CardEmpty(text: ReportCardWords.noGoals.text, action: ReportCardWords.noGoals.action) { desk?.isAddingGoal = true }
		} else {
			let columns = card.width >= 5 ? 2 : 1
			ViewThatFits(in: .vertical) {
				goals(progress, showing: 2 * columns, columns: columns)
				goals(progress, showing: columns, columns: columns)
				goals(progress, showing: columns, columns: columns, countsRest: false)
			}
		}
	}

	private func goals(_ progress: GoalsProgressCard, showing most: Int, columns: Int, countsRest: Bool = true) -> some View {
		let shown = Array(progress.goals.prefix(most))
		return VStack(alignment: .leading, spacing: Spacing.s3) {
			ViewThatFits(in: .horizontal) {
				HStack(alignment: .firstTextBaseline, spacing: Spacing.s4) {
					added(progress)
					Spacer(minLength: 0)
					onTrack(progress)
				}
				VStack(alignment: .leading, spacing: Spacing.s1) {
					added(progress)
					onTrack(progress)
				}
			}
			LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Spacing.s4, alignment: .leading), count: columns), alignment: .leading, spacing: Spacing.s3) {
				ForEach(shown) { goal in
					GoalMark(goal: goal, format: format, action: desk.map { desk in { desk.workspace.go(to: .goal(id: goal.id), arrival: .drill) } })
				}
			}
			if countsRest, progress.goals.count > shown.count {
				Text(ReportCardWords.more(progress.goals.count - shown.count))
					.foregroundStyle(.textSecondary)
			}
		}
		.font(.text(.body))
	}

	private func added(_ progress: GoalsProgressCard) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s0) {
			Text(ReportCardWords.addedThisMonth).foregroundStyle(.textSecondary)
			Text(format.amount(progress.addedThisMonth)).font(.figures(leadSize, weight: .semibold))
		}
		.fixedSize()
		.accessibilityElement(children: .combine)
		.accessibilityIdentifier("ownCard.added")
	}

	@ViewBuilder private func onTrack(_ progress: GoalsProgressCard) -> some View {
		if progress.dated > 0 {
			Text(ReportCardWords.onTrack(progress.onTrack, of: progress.dated))
				.foregroundStyle(.textSecondary)
				.fixedSize()
				.accessibilityIdentifier("ownCard.onTrack")
		}
	}
}

// MARK: Fitting

/// How much a card has room for. The chart goes before a line does.
struct CardDensity: Hashable {
	let showsChart: Bool
	let lines: Int
	var showsDates = true
}

/// The fullest layout that fits the card's height.
private struct CardFit<Content: View>: View {
	@ViewBuilder let content: (CardDensity) -> Content

	var body: some View {
		ViewThatFits(in: .vertical) {
			column(CardDensity(showsChart: true, lines: 2))
			column(CardDensity(showsChart: true, lines: 1))
			column(CardDensity(showsChart: false, lines: 1))
			column(CardDensity(showsChart: false, lines: 0))
			column(CardDensity(showsChart: false, lines: 0, showsDates: false))
		}
	}

	private func column(_ density: CardDensity) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s3) { content(density) }
			.frame(maxWidth: .infinity, alignment: .leading)
	}
}

// MARK: Parts

/// A card's leading figure. It's a button when there are transactions behind it.
struct CardLead: View {
	let amount: Int64
	let spokenLabel: String
	var size = TextSize.title
	let format: MoneyFormat
	var action: (() -> Void)?

	var body: some View {
		FigureLink(action: action) {
			Text(format.amount(amount))
				.font(.figures(size, weight: .semibold))
				.foregroundStyle(.textPrimary)
				.lineLimit(1)
				.fixedSize()
				.rowFigureChange(amount)
		}
		.accessibilityLabel("\(spokenLabel), \(format.amount(amount))")
		.accessibilityIdentifier("ownCard.lead")
	}
}

/// "Dec 1 to 26", then "+83.10 against Nov 1 to 26".
struct CardDatesLine: View {
	let dates: CardDates
	let change: CardChange?
	let format: MoneyFormat
	var judged = false
	var compared: (() -> Void)?

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s0) {
			Text(ReportCardWords.dates(dates))
				.font(.text(.body))
				.foregroundStyle(.textSecondary)
				.accessibilityIdentifier("ownCard.dates")
			ChangeLine(change: change, format: format, judged: judged, action: compared)
		}
		.lineLimit(1)
		.minimumScaleFactor(0.85)
		.fixedSize(horizontal: false, vertical: true)
	}
}

/// "+83.10 against Nov 1 to 26", which opens those dates. More income is good
/// and less is bad; nothing else is judged (RC-1.5).
struct ChangeLine: View {
	let change: CardChange?
	let format: MoneyFormat
	var judged = false
	var action: (() -> Void)?

	var body: some View {
		if let change {
			FigureLink(action: action) {
				Text(ReportCardWords.change(change, format: format))
					.font(.text(.body))
					.foregroundStyle(judged && change.amount != 0 ? Color.tone(change.amount > 0 ? .success : .danger, .ink) : .textSecondary)
			}
			.accessibilityIdentifier("ownCard.change")
		}
	}
}

/// A figure RC puts beside the first, with its own label.
struct CardSecondary: View {
	let label: String
	let value: String
	var notes: [String] = []

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s0) {
			Text(label).font(.text(.caption)).foregroundStyle(.textSecondary)
			Text(value).font(.figures(.body, weight: .semibold))
			ForEach(notes, id: \.self) { note in
				Text(note).font(.figures(.caption, weight: .regular)).foregroundStyle(.textSecondary)
			}
		}
		.fixedSize()
		.accessibilityElement(children: .combine)
	}
}

/// A figure that opens what's behind it, with the hover fill a page summary uses.
struct FigureLink<Label: View>: View {
	let action: (() -> Void)?
	@ViewBuilder let label: Label
	@State private var isHovering = false

	var body: some View {
		if let action {
			Button(action: action) { label }
				.buttonStyle(.plain)
				.background {
					RoundedRectangle(cornerRadius: Radius.field)
						.fill(isHovering ? Color.surfaceHover : .clear)
						.padding(.horizontal, -Spacing.s1)
				}
				.onHover { isHovering = $0 }
				.motion(.instant, value: isHovering)
		} else {
			label.accessibilityElement(children: .combine)
		}
	}
}

struct FigureRow: View {
	let title: String
	let amount: Int64
	let format: MoneyFormat
	var action: (() -> Void)?

	var body: some View {
		FigureLink(action: action) {
			HStack(spacing: Spacing.s2) {
				Text(title).lineLimit(1).truncationMode(.tail)
				Spacer(minLength: Spacing.s2)
				Text(format.amount(amount)).font(.figures(.body)).fixedSize()
			}
			.font(.text(.body))
			.frame(minHeight: Size.controlSmall)
			.contentShape(.rect)
		}
	}
}

/// A part of the total (RC-2.1). `share` is its width in the bar, none when the
/// part is negative (RC-1.7).
struct MoneyPart: Identifiable {
	let id: String
	let title: String
	let figure: CardFigure
	let token: ColorToken
	var action: (() -> Void)?
	var sort: (() -> Void)?

	@MainActor static func all(_ card: MoneyWentCard, desk: CardDesk?) -> [MoneyPart] {
		func part(_ id: String, _ title: String, _ figure: CardFigure, _ token: ColorToken, _ drill: ReportDrill) -> MoneyPart {
			MoneyPart(id: id, title: title, figure: figure, token: token, action: desk?.opening(title, figure.count, drill))
		}
		var parts = [
			part("spending", ReportCardWords.spending, card.spending, .chartExpense, card.drill(.expenses)),
			part("debtPaydown", ReportCardWords.debtPaydown, card.debtPaydown, .chartDebtPaydown, card.drill(.debtPaydown)),
			part("savings", ReportCardWords.savings, card.savings, .chartSavings, card.drill(.savings))
		]
		if card.unreviewedOut.count > 0 {
			var unreviewed = part("unreviewed", ReportCardWords.unreviewed, card.unreviewedOut, .chartUnallocated, card.drill(.unreviewedOut))
			if let desk, desk.canEdit { unreviewed.sort = { desk.filePayments(card.drill(.unreviewedOut)) } }
			parts.append(unreviewed)
		}
		return parts
	}
}

struct PartRow: View {
	let part: MoneyPart
	let format: MoneyFormat

	var body: some View {
		HStack(spacing: Spacing.s2) {
			RoundedRectangle(cornerRadius: Radius.bar)
				.fill(Color(part.token))
				.strokeBorder(Color.chartEdge(part.token), lineWidth: 1)
				.frame(width: 10, height: 10)
				.accessibilityHidden(true)
			FigureRow(title: part.title, amount: part.figure.amount, format: format, action: part.action)
				.accessibilityIdentifier("ownCard.part.\(part.id)")
			if let sort = part.sort {
				Button(ReportCardWords.sort, action: sort)
					.buttonStyle(.ghost)
					.controlSize(.small)
					.accessibilityIdentifier("ownCard.sort")
			}
		}
	}
}

/// The parts as one bar, 12 tall with 2 pt gaps. The rows under it say the
/// figures, so the bar itself is hidden from VoiceOver.
struct PartsBar: View {
	let parts: [MoneyPart]
	var height: CGFloat = 12

	var body: some View {
		let drawn = parts.filter { $0.figure.amount > 0 }
		let total = CGFloat(drawn.reduce(0) { $0 + Double($1.figure.amount) })
		GeometryReader { proxy in
			let gaps = CGFloat(max(drawn.count - 1, 0)) * Spacing.s0
			HStack(spacing: Spacing.s0) {
				ForEach(drawn) { part in
					RoundedRectangle(cornerRadius: Radius.bar)
						.fill(Color(part.token))
						.strokeBorder(Color.chartEdge(part.token), lineWidth: 1)
						.frame(width: max((proxy.size.width - gaps) * CGFloat(part.figure.amount) / max(total, 1), 2))
				}
			}
			.motion(.fast, value: drawn.map(\.figure.amount))
		}
		.frame(height: drawn.isEmpty ? 0 : height)
		.accessibilityHidden(true)
	}
}

private struct IncomeAndExpenses: View {
	let card: NetProfitCard
	let format: MoneyFormat
	let showsBars: Bool
	let desk: CardDesk?

	var body: some View {
		let largest = Double(max(card.income.amount, card.expenses.amount, 1))
		VStack(spacing: Spacing.s2) {
			row("income", ReportCardWords.income, card.income, .moneyIncomeFill, card.drill(.income), largest)
			row("expenses", ReportCardWords.expenses, card.expenses, .chartExpense, card.drill(.expenses), largest)
		}
	}

	private func row(_ id: String, _ title: String, _ figure: CardFigure, _ token: ColorToken, _ drill: ReportDrill, _ largest: Double) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s1) {
			FigureRow(title: title, amount: figure.amount, format: format, action: desk?.opening(title, figure.count, drill))
				.accessibilityIdentifier("ownCard.\(id)")
			if showsBars {
				GeometryReader { proxy in
					RoundedRectangle(cornerRadius: Radius.bar)
						.fill(Color(token))
						.strokeBorder(Color.chartEdge(token), lineWidth: 1)
						.frame(width: figure.amount > 0 ? max(proxy.size.width * CGFloat(Double(figure.amount) / largest), 2) : 0)
						.motion(.fast, value: figure.amount)
				}
				.frame(height: 8)
				.accessibilityHidden(true)
			}
		}
	}
}

struct LoanRow: View {
	let loan: CardLoan
	let format: MoneyFormat
	let drill: ReportDrill
	let desk: CardDesk?
	@Environment(\.identities) private var identities

	var body: some View {
		VStack(alignment: .leading, spacing: 0) {
			HStack(spacing: Spacing.s2) {
				AccountTile(shown: identities.shown(forAccount: loan.accountId, name: loan.name), size: Size.symbol, account: loan.accountId, name: loan.name)
					.accessibilityHidden(true)
				FigureRow(title: ReportCardWords.account(loan.name, deleted: loan.deleted), amount: loan.paid.amount, format: format, action: desk?.opening(loan.name, loan.paid.count, drill))
					.accessibilityIdentifier("ownCard.loan.\(loan.accountId)")
			}
			ForEach([loan.samePayment.map { ReportCardWords.spentWith($0.amount, format: format) }, ReportCardWords.addedInterest(loan.addedInterest.amount, format: format)].compactMap(\.self), id: \.self) { line in
				Text(line)
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
					.padding(.leading, Size.symbol + Spacing.s2)
			}
		}
	}
}

/// BL-6's figure with its "about" or both ends of a range, never shortened.
private struct BillAmountText: View {
	let figure: BillFigure
	let size: TextSize
	let format: MoneyFormat

	var body: some View {
		let words = BillWords.figure(figure, format: format)
		if let figures = words.figures {
			ViewThatFits(in: .horizontal) {
				line(words.qualifier, figures)
				if let ends = BillWords.rangeEnds(figure, format: format) {
					VStack(alignment: .leading, spacing: 0) {
						line(words.qualifier, ends.low)
						line(nil, ends.high)
					}
				}
			}
			if let note = words.note { Text(note).font(.text(.caption)).foregroundStyle(.textSecondary) }
		} else {
			Text(words.note ?? "").font(.text(.heading, weight: .semibold))
		}
	}

	private func line(_ qualifier: String?, _ figures: String) -> some View {
		HStack(alignment: .firstTextBaseline, spacing: Spacing.s1) {
			if let qualifier { Text(qualifier).foregroundStyle(.textSecondary) }
			Text(figures).font(.figures(size, weight: .semibold))
		}
		.fixedSize()
	}
}

private struct NextBillRow: View {
	let bill: BillCard
	let format: MoneyFormat
	let today: String

	var body: some View {
		let name = bill.shownName
		HStack(spacing: Spacing.s2) {
			Group {
				if let icon = GoalIcon(bill.icon) {
					GoalIconView(icon: icon, size: 13)
				} else {
					Text(name.prefix(1).uppercased()).font(.text(.caption, weight: .semibold)).foregroundStyle(.textSecondary)
				}
			}
			.frame(width: Size.symbol, height: Size.symbol)
			.background(Color.surfaceControl, in: .rect(cornerRadius: Radius.bar))
			.accessibilityHidden(true)
			Text(name).lineLimit(1).truncationMode(.tail)
			Text(BillWords.day(bill.date, today: today))
				.foregroundStyle(.textSecondary)
				.fixedSize()
			Spacer(minLength: Spacing.s2)
			let words = BillWords.figure(bill.amount, format: format)
			Text([words.qualifier, words.figures ?? words.note].compactMap(\.self).joined(separator: " "))
				.font(.figures(.body))
				.fixedSize()
		}
		.frame(minHeight: Size.controlSmall)
		.accessibilityElement(children: .combine)
		.accessibilityIdentifier("ownCard.nextBill")
	}
}

struct GoalMark: View {
	let goal: GoalSummary
	let format: MoneyFormat
	let action: (() -> Void)?

	var body: some View {
		let words = GoalWords(goal, format: format)
		FigureLink(action: action) {
			HStack(spacing: Spacing.s3) {
				GoalRing(goal: goal, tone: goal.tone.design, size: Size.ring - 5, lineWidth: 5)
					.overlay {
						if goal.state != .reached {
							Text("\(goal.progressPercent)%").font(.figures(.caption, weight: .semibold))
						}
					}
				VStack(alignment: .leading, spacing: Spacing.s0) {
					Text(goal.name).font(.text(.body, weight: .medium)).lineLimit(1).truncationMode(.tail)
					Label {
						Text(ReportCardWords.goalAmount(goal, format: format))
							.foregroundStyle(.textSecondary)
					} icon: {
						Image(systemName: words.tone.symbol ?? "checkmark.circle")
							.imageScale(.small)
							.foregroundStyle(Color(words.tone.text))
					}
					.font(.figures(.caption, weight: .regular))
					.lineLimit(2)
					.fixedSize(horizontal: false, vertical: true)
				}
				Spacer(minLength: 0)
			}
			.contentShape(.rect)
		}
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(Self.spoken(goal, format: format))
		.accessibilityAddTraits(action == nil ? [] : .isButton)
		.accessibilityAction { action?() }
		.accessibilityIdentifier("ownCard.goal.\(goal.id)")
	}
	static func spoken(_ goal: GoalSummary, format: MoneyFormat) -> String {
		"\(goal.name), \(goal.progressPercent)%, \(ReportCardWords.goalAmount(goal, format: format)), \(GoalWords(goal, format: format).note)"
	}
}

/// RC's sentence in the card's middle, with the one thing that would fill it.
private struct CardEmpty: View {
	let text: String
	let action: String?
	var importing: (() -> Void)?
	let run: () -> Void

	var body: some View {
		VStack(spacing: Spacing.s2) {
			Text(text)
				.font(.text(.body))
				.foregroundStyle(.textSecondary)
				.multilineTextAlignment(.center)
				.fixedSize(horizontal: false, vertical: true)
			if let action {
				Button(action, action: run)
					.buttonStyle(.ghost)
					.accessibilityIdentifier("ownCard.emptyAction")
			}
			if let importing {
				Button(ReportCardWords.importTransactions, action: importing)
					.buttonStyle(.ghost)
					.accessibilityIdentifier("ownCard.emptyImport")
			}
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.containerIdentifier("ownCard.empty")
	}
}

// MARK: Lines

/// What a figure can't say, with what to do about it. It isn't a warning:
/// the numbers are right (RC-5.3), and it can't be dismissed.
struct CardNote: Identifiable {
	let id: String
	let text: String
	var action: (title: String, run: () -> Void)?
	var show: (() -> Void)?

	@MainActor private static func unsorted(_ figure: CardFigure, _ envelopes: [CardEnvelope], isExpenses: Bool, dates: CardDates, drill: (String) -> ReportDrill, desk: CardDesk?, format: MoneyFormat) -> CardNote? {
		guard figure.count > 0 else { return nil }
		let subjects = envelopes.compactMap { envelope in
			envelope.categoryId.map { KindFixModel.Subject(categoryID: $0, amount: envelope.figure.amount, payments: drill($0)) }
		}
		return CardNote(
			id: "unsorted",
			text: ReportCardWords.unsorted(figure.amount, isExpenses: isExpenses, format: format),
			action: desk.flatMap { desk in desk.canEdit && !subjects.isEmpty ? (ReportCardWords.sort, { desk.fixKinds(subjects, dates: dates) }) : nil }
		)
	}

	@MainActor private static func onBudget(_ loans: [CardAccount], drill: (String) -> ReportDrill, desk: CardDesk?, format: MoneyFormat) -> [CardNote] {
		loans.map { loan in
			CardNote(
				id: "onBudget.\(loan.accountId)",
				text: ReportCardWords.onBudgetLoan(loan.figure.amount, account: ReportCardWords.account(loan.name, deleted: loan.deleted), format: format),
				action: desk.flatMap { desk in desk.canEdit ? (ReportCardWords.moveOffBudget, { desk.moveOffBudget(loan.accountId) }) : nil },
				show: desk?.opening(loan.name, loan.figure.count, drill(loan.accountId))
			)
		}
	}

	@MainActor static func all(_ card: MoneyWentCard, desk: CardDesk?, format: MoneyFormat) -> [CardNote] {
		var notes: [CardNote] = []
		if let note = unsorted(card.unsorted, card.unsortedEnvelopes, isExpenses: false, dates: card.dates, drill: { card.drill(.unsorted(categoryId: $0)) }, desk: desk, format: format) { notes.append(note) }
		notes += onBudget(card.onBudgetLoans, drill: { card.drill(.onBudgetLoan(accountId: $0)) }, desk: desk, format: format)
		if card.unreviewedIn.count > 0 {
			let show = desk?.opening(ReportCardWords.unreviewed, card.unreviewedIn.count, card.drill(.unreviewedIn))
			notes.append(CardNote(id: "cameIn", text: ReportCardWords.cameIn(card.unreviewedIn.amount, format: format), action: show.map { (ReportCardWords.showTransactions, $0) }))
		}
		return notes
	}

	@MainActor static func all(_ card: NetProfitCard, desk: CardDesk?, format: MoneyFormat) -> [CardNote] {
		[unsorted(card.unsorted, card.unsortedEnvelopes, isExpenses: true, dates: card.dates, drill: { card.drill(.unsorted(categoryId: $0)) }, desk: desk, format: format)].compactMap(\.self)
	}

	@MainActor static func all(_ card: DebtPaydownCard, desk: CardDesk?, format: MoneyFormat) -> [CardNote] {
		var notes = card.uncounted.map { entry -> CardNote in
			let line = card.drill(.uncounted(accountId: entry.accountId, categoryId: entry.envelope.categoryId))
			let fix: (() -> Void)? = desk.flatMap { desk in
				guard desk.canEdit else { return nil }
				guard let category = entry.envelope.categoryId else { return { desk.filePayments(line) } }
				return { desk.fixKinds([.init(categoryID: category, amount: entry.envelope.figure.amount, payments: line)], dates: card.dates) }
			}
			return CardNote(
				id: "uncounted.\(entry.accountId).\(entry.envelope.categoryId ?? "none")",
				text: ReportCardWords.uncounted(entry.envelope.figure.amount, account: ReportCardWords.account(entry.accountName, deleted: entry.accountDeleted), format: format),
				action: fix.map { (ReportCardWords.fix, $0) },
				show: desk?.opening(entry.accountName, entry.envelope.figure.count, line)
			)
		}
		notes += onBudget(card.onBudgetLoans, drill: { card.drill(.onBudgetLoan(accountId: $0)) }, desk: desk, format: format)
		notes += card.misfiled.compactMap { envelope in
			guard let category = envelope.categoryId, let name = envelope.name else { return nil }
			let line = card.drill(.misfiled(categoryId: category))
			return CardNote(
				id: "misfiled.\(category)",
				text: ReportCardWords.misfiled(envelope.figure.amount, envelope: name, format: format),
				action: desk.flatMap { desk in desk.canEdit ? (ReportCardWords.fix, { desk.editFirst(name, line) }) : nil },
				show: desk?.opening(name, envelope.figure.count, line)
			)
		}
		return notes
	}
}

struct CardNotes: View {
	let notes: [CardNote]
	/// How many the card has room for. The rest are on the report it opens.
	let shown: Int
	let more: (() -> Void)?

	var body: some View {
		if !notes.isEmpty {
			VStack(alignment: .leading, spacing: Spacing.s2) {
				Divider().overlay(Color.edgeGrouped)
				ForEach(notes.prefix(shown)) { CardNoteRow(note: $0) }
				if notes.count > shown {
					Button(ReportCardWords.more(notes.count - shown)) { more?() }
						.buttonStyle(.ghost)
						.controlSize(.small)
						.disabled(more == nil)
						.padding(.leading, -Spacing.s2)
						.accessibilityIdentifier("ownCard.moreLines")
				}
			}
		}
	}
}

struct CardNoteRow: View {
	let note: CardNote
	var showsTransactions = false

	var body: some View {
		HStack(alignment: .firstTextBaseline, spacing: Spacing.s2) {
			Text(note.text)
				.font(.text(.body))
				.foregroundStyle(.textSecondary)
				.fixedSize(horizontal: false, vertical: true)
				.frame(maxWidth: .infinity, alignment: .leading)
			if showsTransactions, let show = note.show {
				Button(ReportCardWords.showTransactions, action: show)
					.buttonStyle(.ghost)
					.controlSize(.small)
					.fixedSize()
			}
			if let action = note.action {
				Button(action.title, action: action.run)
					.buttonStyle(.ghost)
					.controlSize(.small)
					.fixedSize()
					.accessibilityIdentifier("ownCard.line.\(note.id)")
			}
		}
	}
}

// MARK: Drills

extension MoneyWentCard {
	func drill(_ line: CardLine) -> ReportDrill { .card(first: dates.first, last: dates.last, line: line) }
	func drill(_ line: NetProfitLine, category: DrillCategory? = nil) -> ReportDrill { .netProfit(first: dates.first, last: dates.last, line: line, category: category) }
}

extension NetProfitCard {
	func drill(_ line: CardLine) -> ReportDrill { .card(first: dates.first, last: dates.last, line: line) }
	func drill(_ line: NetProfitLine) -> ReportDrill { .netProfit(first: dates.first, last: dates.last, line: line, category: nil) }
}

extension DebtPaydownCard {
	func drill(_ line: CardLine) -> ReportDrill { .card(first: dates.first, last: dates.last, line: line) }
	func drill(_ line: NetProfitLine) -> ReportDrill { .netProfit(first: dates.first, last: dates.last, line: line, category: nil) }
}
