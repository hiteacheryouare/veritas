import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// The figure one of Actual's cards leads with, in ST-10.10's words. The card
/// and the page it opens both read it from here.
struct WidgetLead {
	/// What the figure is, for VoiceOver and the opened page.
	let label: String
	let text: String
	var color: Color = .textPrimary
	var note: String?
	/// A second figure beside the first, each with its label.
	var second: (label: String, text: String)?

	@MainActor init?(_ card: DashboardCard, format: MoneyFormat) {
		switch card.content {
		case .netWorth(_, _, _, let netWorth, let change, _, _, _, _, _):
			label = CardWords.netWorth(filtered: card.isFiltered)
			text = format.amount(netWorth)
			if netWorth < 0 { color = .moneyOverspent }
			note = ReportCardWords.signed(change, format: format)
		case .cashFlow(_, _, _, let change):
			label = CardWords.moneyInLessOut
			text = ReportCardWords.signed(change, format: format)
		case .spending(let mode, let compare, let compareTo, let averageFirst, let averageLast, _, _, let difference):
			label = CardWords.comparison(difference, mode: mode, compare: compare, compareTo: compareTo, averageFirst: averageFirst, averageLast: averageLast, format: format)
			if mode == .average, averageFirst == nil {
				text = CardWords.noFigure
				color = .textSecondary
				note = label
			} else {
				text = ReportCardWords.signed(difference, format: format)
				color = Self.spendingInk(difference)
			}
		case .balanceForecast(_, _, _, _, true, let points, let low, _, _, _, _, let lines, _) where lines.isEmpty:
			guard let ending = points.last else { return nil }
			label = CardWords.endingBalance
			text = format.amount(ending.balance)
			if ending.balance < 0 { color = .moneyOverspent }
			second = low.map { (CardWords.lowestBalance, format.amount($0.balance)) }
		case .calendar(let months):
			guard let shown = months.last else { return nil }
			label = CardWords.moneyIn
			text = format.amount(shown.totalIncome)
			second = (CardWords.moneyOut, format.amount(shown.totalExpense))
		case .ageOfMoney(_, _, _, _, let days?, let trend, false):
			label = WidgetKind.ageOfMoney.title
			text = CardWords.days(days)
			note = trend.words
		case .crossover(_, _, _, _, _, _, _, _, _, _, let years, _, _):
			label = CardWords.yearsToCrossover
			text = years.map { $0.formatted(.number.precision(.fractionLength(0...1))) } ?? CardWords.noFigure
		case .monteCarlo(let percent, _, let endAge, _, _):
			label = CardWords.successRateLabel(endAge: endAge)
			text = CardWords.successRate(percent)
			note = CardWords.successRateLabel(endAge: endAge)
		default:
			return nil
		}
	}

	/// ST-10.10: less than the comparison is good, more is bad, the same is neither.
	static func spendingInk(_ difference: Int64) -> Color {
		difference == 0 ? .textSecondary : .tone(difference > 0 ? .danger : .success, .ink)
	}

	/// Kinds whose label isn't said by the card's own title.
	fileprivate static func showsLabel(_ kind: WidgetKind?) -> Bool {
		switch kind {
		case .balanceForecast, .calendar, .crossover, .cashFlow: true
		default: false
		}
	}
}

extension DashboardCard {
	/// "Net profit, 2,030.00, +83.10 from Nov 1 to 26, Dec 1 to 26": what VoiceOver
	/// calls the card, and what the editor announces once a change has settled.
	@MainActor func spoken(format: MoneyFormat) -> String {
		var parts = [title ?? kind?.title ?? rawKind]
		func add(_ figure: Int64, _ change: CardChange?, _ dates: CardDates) {
			parts.append(format.amount(figure))
			if let change { parts.append(ReportCardWords.change(change, format: format)) }
			parts.append(ReportCardWords.dates(dates))
		}
		switch content {
		case .moneyWent(let card): add(card.total.amount, card.change, card.dates)
		case .netProfit(let card): add(card.netProfit.amount, card.change, card.dates)
		case .debtPaydown(let card): add(card.paydown.amount, card.change, card.dates)
		case .billsMonth(let card): parts.append("\(BillWords.leftToPay(through: card.through)), \(BillWords.spoken(card.leftToPay, format: format))")
		case .goalsProgress(let card): parts.append("\(ReportCardWords.addedThisMonth), \(format.amount(card.addedThisMonth))")
		default:
			if let lead = WidgetLead(self, format: format) {
				parts += [lead.text, lead.label]
			}
			if let subtitle { parts.append(subtitle) }
		}
		return parts.joined(separator: ", ")
	}
}

/// A card as a page draws it: its title row, then its figures and chart. The
/// grid, the gallery and the editor's preview all draw this one.
struct DashboardCardFace<Accessory: View>: View {
	static var titleHeight: CGFloat { 40 }

	let card: DashboardCard
	let format: MoneyFormat
	var desk: CardDesk?
	var openReport: (() -> Void)?
	/// Off where the card's name is already beside it, as in the gallery.
	var showsTitle = true
	@ViewBuilder let accessory: Accessory

	var body: some View {
		VStack(alignment: .leading, spacing: 0) {
			if hasTitleRow { titleRow }
			content
				.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
				.padding(.top, hasTitleRow ? 0 : Spacing.s4)
			if let notice = card.notice {
				Text(notice)
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
					.padding(.top, Spacing.s1)
					.accessibilityIdentifier("widget.\(card.id).notice")
			}
		}
		.padding(.horizontal, Spacing.s4)
		.padding(.bottom, Spacing.s4)
		.overlay(alignment: .topTrailing) {
			if card.title == nil { accessory.padding(Spacing.s1) }
		}
	}

	private var hasTitleRow: Bool { showsTitle && card.title != nil }

	private var titleRow: some View {
		HStack(spacing: Spacing.s1) {
			Text(card.title ?? "")
				.font(.text(.heading, weight: .semibold))
				.lineLimit(1)
				.truncationMode(.tail)
				.help(card.title ?? "")
			if let caption = caption { InfoButton(caption: caption) }
			Spacer(minLength: 0)
		}
		.frame(height: Self.titleHeight)
		.overlay(alignment: .trailing) { accessory.padding(.trailing, -Spacing.s2) }
	}

	private var caption: String? {
		card.kind.flatMap { $0.isOwn ? ReportCardWords.about($0) : nil } ?? CardWords.caption(card)
	}

	@ViewBuilder private var content: some View {
		if card.kind?.isOwn == true {
			OwnCardBody(card: card, format: format, desk: desk, openReport: openReport)
		} else {
			VStack(alignment: .leading, spacing: Spacing.s3) {
				if let lead = WidgetLead(card, format: format) { figures(lead) } else if let range = card.subtitle { rangeLine(range) }
				WidgetBody(card: card, format: format)
					.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
			}
		}
	}

	@ViewBuilder private func figures(_ lead: WidgetLead) -> some View {
		let size: TextSize = card.kind == .spending ? .headline : (card.width >= 5 ? .headline : .title)
		VStack(alignment: .leading, spacing: Spacing.s0) {
			HStack(alignment: .lastTextBaseline, spacing: Spacing.s4) {
				figure(WidgetLead.showsLabel(card.kind) ? lead.label : nil, lead.text, size, lead.color)
					.accessibilityElement(children: .ignore)
					.accessibilityLabel(lead.label)
					.accessibilityValue(lead.text)
					.accessibilityAddTraits(.isStaticText)
					.accessibilityIdentifier("widget.lead")
				Spacer(minLength: 0)
				if let second = lead.second { figure(second.label, second.text, .body, .textPrimary) }
			}
			rangeLine([lead.note, card.kind == .spending ? nil : card.subtitle].compactMap(\.self).joined(separator: " · "))
		}
	}

	private func figure(_ label: String?, _ text: String, _ size: TextSize, _ color: Color) -> some View {
		VStack(alignment: .leading, spacing: 0) {
			if let label { Text(label).font(.text(.caption)).foregroundStyle(.textSecondary) }
			Text(text)
				.font(.figures(size, weight: .semibold))
				.foregroundStyle(color)
				.rowFigureChange(text)
		}
		.lineLimit(1)
		.fixedSize()
	}

	@ViewBuilder private func rangeLine(_ text: String) -> some View {
		if !text.isEmpty {
			Text(text)
				.font(.text(.body))
				.foregroundStyle(.textSecondary)
				.lineLimit(2)
				.fixedSize(horizontal: false, vertical: true)
		}
	}
}

extension DashboardCardFace where Accessory == EmptyView {
	init(card: DashboardCard, format: MoneyFormat, showsTitle: Bool = true) {
		self.init(card: card, format: format, showsTitle: showsTitle) { EmptyView() }
	}
}

extension DashboardCard {
	func drawn(at size: (width: Int64, height: Int64)) -> DashboardCard {
		var card = self
		(card.width, card.height) = size
		return card
	}
}

/// A card drawn to be looked at, in the gallery and the editor: the size it has
/// on a page, with nothing in it to click.
struct CardPreview: View {
	/// A column of a page at its usual width.
	private static let column: CGFloat = 70

	let card: DashboardCard
	let format: MoneyFormat
	let size: (width: Int64, height: Int64)

	static func frame(_ size: (width: Int64, height: Int64)) -> CGSize {
		CGSize(
			width: CGFloat(size.width) * column + CGFloat(size.width - 1) * DashboardGrid.gap,
			height: CGFloat(size.height) * DashboardGrid.rowHeight + CGFloat(size.height - 1) * DashboardGrid.gap
		)
	}

	var body: some View {
		DashboardCardFace(card: card.drawn(at: size), format: format)
			.background(.surfaceGrouped, in: .rect(cornerRadius: Radius.section))
			.overlay { RoundedRectangle(cornerRadius: Radius.section).strokeBorder(Color.edgeGrouped) }
			.allowsHitTesting(false)
	}
}
