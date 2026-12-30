import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// One month of bills, paychecks and scheduled transactions by day, and the
/// selected day's cards under it (BL-8). The grid is one keyboard stop:
/// arrows move by day and week, T goes to today, Return goes into the day's
/// cards and Esc comes back.
struct BillCalendar: View {
	let model: BillsModel
	let calendar: BillCalendarModel
	@Binding var paying: BillCard?
	let scroller: ScrollViewProxy
	@State private var width: CGFloat = 0
	@State private var clicks = CalendarClicks()
	@FocusState private var focus: Stop?
	@Environment(\.focusRequest) private var focusRequest
	@Environment(\.colorSchemeContrast) private var contrast

	private enum Stop: Hashable {
		case grid
		case card(String)
	}

	static let rowsCell: CGFloat = 128
	private static func dayID(_ date: String) -> String { "day.\(date)" }

	private var entries: [CalendarEntry] { calendar.day(calendar.selected)?.entries ?? [] }
	/// Mark Paid's popover hangs from the selected day's card. Left open without one, it would come back on another day.
	private var canStillPay: Bool {
		entries.contains { $0.billId == paying?.billId && $0.payable(on: calendar.selected, in: model) != nil }
	}
	private var hairline: Color { contrast == .increased ? .textTertiary : .edgeGrouped }

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s6) {
			VStack(spacing: 0) {
				header
				Rectangle().fill(hairline).frame(height: 1)
				weekdays
				ZStack(alignment: .top) {
					grid
						.id(calendar.month)
						.motionTransition(.fade)
				}
				.motion(.fast, value: calendar.month)
				.focusable()
				.focusEffectDisabled()
				.focused($focus, equals: .grid)
				.pageKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
					guard press.modifiers.isDisjoint(with: BudgetKeys.chordKeys) else { return .ignored }
					let days = switch press.key {
					case .leftArrow: -1
					case .rightArrow: 1
					case .upArrow: -7
					default: 7
					}
					Task { await calendar.move(byDays: days) }
					return .handled
				}
				.pageKeyPress("t") {
					Task { await calendar.goToToday() }
					return .handled
				}
				.pageKeyPress(.return) {
					guard let first = entries.first else { return .ignored }
					focus = .card(first.key)
					scroller.scrollTo(first.key)
					return .handled
				}
				.accessibilityElement(children: .contain)
				.accessibilityLabel(BillWords.month(calendar.month))
				.accessibilityIdentifier("bills.calendar")
			}
			.clipShape(.rect(cornerRadius: Radius.section, style: .continuous))
			.cardSurface()
			.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
			day
				.id(Self.dayID(calendar.selected))
				.motionTransition(.fade)
				.motion(.fast, value: calendar.selected)
		}
		.onAppear { Task { @MainActor in focus = .grid } }
		.onChange(of: canStillPay) { _, canPay in
			if !canPay { paying = nil }
		}
		.onChange(of: focusRequest) {
			focus = nil
			Task { @MainActor in focus = .grid }
		}
	}

	private var header: some View {
		HStack(spacing: Spacing.s2) {
			Text(BillWords.month(calendar.month))
				.font(.text(.heading, weight: .semibold))
				.accessibilityAddTraits(.isHeader)
				.accessibilityIdentifier("bills.calendar.month")
			Spacer(minLength: Spacing.s3)
			Button(BillWords.today) { Task { await calendar.goToToday() } }
				.buttonStyle(.ghost)
				.controlSize(.small)
				.accessibilityIdentifier("bills.calendar.today")
			step(-1, "chevron.left", BillWords.previousMonth, .leftArrow, "bills.calendar.previous")
			step(1, "chevron.right", BillWords.nextMonth, .rightArrow, "bills.calendar.next")
		}
		.padding(.horizontal, Spacing.s4)
		.frame(height: Size.row)
	}

	private func step(_ months: Int, _ symbol: String, _ label: String, _ key: KeyEquivalent, _ identifier: String) -> some View {
		Button { Task { await calendar.step(by: months) } } label: { Image(systemName: symbol) }
			.buttonStyle(.icon)
			.keyboardShortcut(key, modifiers: .command)
			.help(label)
			.accessibilityLabel(label)
			.accessibilityIdentifier(identifier)
	}

	private var weekdays: some View {
		HStack(spacing: 0) {
			ForEach(BillCalendarModel.weekdays(), id: \.full) { weekday in
				Text(weekday.short)
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
					.frame(maxWidth: .infinity, alignment: .leading)
					.padding(.leading, Spacing.s2)
					.accessibilityLabel(weekday.full)
			}
		}
		.frame(height: Size.control)
	}

	private var grid: some View {
		Grid(horizontalSpacing: 0, verticalSpacing: 0) {
			ForEach(calendar.weeks, id: \.first?.id) { week in
				GridRow {
					ForEach(week) { cell in
						dayCell(cell)
							.overlay(alignment: .top) { Rectangle().fill(hairline).frame(height: 1) }
							.overlay(alignment: .leading) {
								if cell.id != week.first?.id { Rectangle().fill(hairline).frame(width: 1) }
							}
					}
				}
			}
		}
	}

	@ViewBuilder private func dayCell(_ cell: BillCalendarModel.Cell) -> some View {
		if cell.isInMonth {
			let entries = calendar.day(cell.id)?.entries ?? []
			let isSelected = calendar.selected == cell.id
			CalendarDayCell(cell: cell, entries: entries, isToday: cell.id == calendar.today, showsRows: width / 7 >= Self.rowsCell, model: model) { entry in
				clicks.clickedEntry(on: cell.id)
				select(cell.id, showing: entry.key)
			}
			.background(isSelected ? Color.accentSoft : .clear)
			.overlay { corners(of: cell).strokeBorder(isSelected ? Color.focusRing : .clear, lineWidth: 2) }
			.contentShape(.rect)
			.simultaneousGesture(TapGesture(count: 2).onEnded { if clicks.startsBill(on: cell.id) { start(on: cell.id) } })
			.simultaneousGesture(TapGesture().onEnded { select(cell.id) })
			.accessibilityElement(children: .ignore)
			.accessibilityLabel(BillWords.calendarDay(cell.id, entries: entries, today: calendar.today))
			.accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
			.accessibilityAction { select(cell.id) }
			.accessibilityIdentifier("bills.calendar.day.\(cell.id)")
		} else {
			Color.clear
				.frame(maxWidth: .infinity, minHeight: Size.calendarRow, maxHeight: .infinity)
				.accessibilityHidden(true)
		}
	}

	/// Square, but for the month's last cells, which sit in the card's round corners.
	private func corners(of cell: BillCalendarModel.Cell) -> UnevenRoundedRectangle {
		let last = calendar.weeks.last
		return UnevenRoundedRectangle(
			bottomLeadingRadius: cell.id == last?.first?.id ? Radius.section : 0,
			bottomTrailingRadius: cell.id == last?.last?.id ? Radius.section : 0,
			style: .continuous
		)
	}

	private func select(_ date: String, showing card: String? = nil) {
		Task {
			await calendar.select(date)
			focus = .grid
			guard calendar.day(date)?.entries.isEmpty == false else { return }
			Motion.perform(.fast) { scroller.scrollTo(card ?? Self.dayID(date)) }
		}
	}

	private func start(on date: String) {
		guard !model.isReadOnly else { return }
		Task { await model.startNew(.bill, on: date) }
	}

	// MARK: The selected day

	private var day: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			ViewThatFits(in: .horizontal) {
				HStack(alignment: .firstTextBaseline, spacing: Spacing.s5) {
					dayTitle
					Spacer(minLength: Spacing.s4)
					totals
				}
				VStack(alignment: .leading, spacing: Spacing.s1) {
					dayTitle
					totals
				}
			}
			if entries.isEmpty {
				HStack(spacing: Spacing.s3) {
					Text(calendar.isMonthEmpty ? BillWords.nothingThisMonth : BillWords.nothingThisDay)
						.foregroundStyle(.textSecondary)
					Button(BillWords.newBillThisDay) { start(on: calendar.selected) }
						.buttonStyle(.ghost)
						.controlSize(.small)
						.disabled(model.isReadOnly)
						.accessibilityIdentifier("bills.calendar.newBill")
				}
				.font(.text(.body))
				.padding(.leading, Spacing.s1)
			} else {
				BillLane("", id: "bills.calendar.cards", items: entries, itemID: \.key) { entry in
					CalendarEntryCard(entry: entry, date: calendar.selected, model: model, isFocused: focus == .card(entry.key), paying: $paying)
						.focusable()
						.focusEffectDisabled()
						.focused($focus, equals: .card(entry.key))
						.id(entry.key)
				}
				.pageKeyPress(.escape) {
					focus = .grid
					return .handled
				}
				.pageKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
					guard case .card(let key) = focus else { return .ignored }
					let columns = BillLane<CalendarEntry, CalendarEntryCard, EmptyView>.columns(in: width)
					if let next = GridSteps(lanes: [entries.map(\.key)], columns: columns).next(press.key, from: key) {
						focus = .card(next)
						scroller.scrollTo(next)
					}
					return .handled
				}
			}
		}
	}

	private var dayTitle: some View {
		SectionTitle(BillWords.longDay(calendar.selected, today: calendar.today))
			.fixedSize()
			.accessibilityIdentifier("bills.calendar.dayTitle")
	}

	private var totals: some View {
		HStack(spacing: Spacing.s4) {
			ForEach(calendar.day(calendar.selected).map { BillWords.dayTotals($0, format: model.format) } ?? [], id: \.label) { total in
				HStack(alignment: .firstTextBaseline, spacing: Spacing.s1) {
					Text(total.label)
						.font(.text(.body))
						.foregroundStyle(.textSecondary)
					Text(total.figure)
						.font(.figures(.body, weight: .semibold))
				}
				.fixedSize()
				.accessibilityElement(children: .combine)
			}
		}
	}
}

extension CalendarEntry {
	/// A bill can be both paid and still due on one day.
	var key: String { "\(billId).\(state)" }

	/// The bill's one payable card, on a day it covers.
	@MainActor func payable(on date: String, in model: BillsModel) -> BillCard? {
		guard filing != .scheduled, let card = model.card(billId) else { return nil }
		switch state {
		case .missed, .due: return card
		case .upcoming: return card.date == date ? card : nil
		case .paid, .received, .paused: return nil
		}
	}
}

extension BillLook {
	init(_ entry: CalendarEntry) {
		switch entry.state {
		case .missed: self = .missed
		case .due: self = .dueToday
		case .upcoming: self = entry.flow == .in ? .expected : .due
		case .paid: self = .paid
		case .received: self = .received
		case .paused: self = .stopped
		}
	}
}

/// An entry's state as one mark. An upcoming bill has none.
struct CalendarGlyph {
	let symbol: String
	let color: Color

	init?(_ entry: CalendarEntry, contrast: ColorSchemeContrast) {
		let ink: ToneSlot = contrast == .increased ? .inkStrong : .ink
		switch entry.state {
		case .missed: (symbol, color) = ("xmark.circle.fill", .tone(.danger, ink))
		case .due where entry.flow == .in, .upcoming where entry.flow == .in: (symbol, color) = ("arrow.down.circle", .textSecondary)
		case .due: (symbol, color) = ("exclamationmark.circle.fill", .tone(.warning, ink))
		case .upcoming: return nil
		case .paid: (symbol, color) = ("checkmark.circle.fill", .tone(.success, ink))
		case .received: (symbol, color) = ("arrow.down.circle.fill", .tone(.info, ink))
		case .paused: (symbol, color) = ("pause.circle.fill", .textTertiary)
		}
	}
}

/// A day's number and what it holds: up to three named rows, or up to four tiles where the page is narrow.
private struct CalendarDayCell: View {
	let cell: BillCalendarModel.Cell
	let entries: [CalendarEntry]
	let isToday: Bool
	let showsRows: Bool
	let model: BillsModel
	let open: (CalendarEntry) -> Void
	@Environment(\.colorSchemeContrast) private var contrast

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s1) {
			Text("\(cell.day)")
				.font(.figures(.caption, weight: .medium))
				.foregroundStyle(isToday ? Color.textOnAccent : .textPrimary)
				.frame(minWidth: Size.iconTileSmall, minHeight: Size.iconTileSmall, alignment: isToday ? .center : .leading)
				.background { if isToday { Circle().fill(Color.accentFill) } }
			if showsRows { rows } else { tiles }
		}
		.padding(Spacing.s2)
		.frame(maxWidth: .infinity, minHeight: Size.calendarRow, maxHeight: .infinity, alignment: .topLeading)
	}

	/// Increase Contrast leaves it to the pause mark.
	private func fade(_ entry: CalendarEntry) -> Double { entry.state == .paused && contrast != .increased ? 0.45 : 1 }

	private var rows: some View {
		let shown = entries.count > 3 ? 2 : entries.count
		return VStack(alignment: .leading, spacing: Spacing.s0) {
			ForEach(entries.prefix(shown), id: \.key) { row($0) }
			if entries.count > shown {
				Text(BillWords.more(entries.count - shown))
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
					.frame(height: Size.iconTileSmall)
			}
		}
	}

	private func row(_ entry: CalendarEntry) -> some View {
		HStack(spacing: Spacing.s1) {
			IconTile(icon: model.icon(entry.billId, stored: entry.icon), name: entry.shownName, size: Size.iconTileSmall)
			Text(entry.shownName)
				.font(.text(.caption, weight: entry.needsYou ? .semibold : .regular))
				.foregroundStyle(entry.isDone ? .textSecondary : .textPrimary)
				.lineLimit(1)
				.frame(maxWidth: .infinity, alignment: .leading)
			if let glyph = CalendarGlyph(entry, contrast: contrast) {
				Image(systemName: glyph.symbol)
					.font(.text(.caption))
					.foregroundStyle(glyph.color)
			}
		}
		.frame(height: Size.iconTileSmall)
		.opacity(fade(entry))
		.contentShape(.rect)
		.simultaneousGesture(TapGesture().onEnded { open(entry) })
		.help(BillWords.calendarEntry(entry, format: model.format))
	}

	private var tiles: some View {
		let shown = entries.count > 4 ? 3 : entries.count
		return VStack(alignment: .leading, spacing: Spacing.s2) {
			ForEach(Array(stride(from: 0, to: min(entries.count, 4), by: 2)), id: \.self) { start in
				HStack(spacing: Spacing.s2) {
					ForEach(start..<min(start + 2, min(entries.count, 4)), id: \.self) { index in
						if index < shown {
							tile(entries[index])
						} else {
							Text("+\(entries.count - shown)")
								.font(.text(.caption))
								.foregroundStyle(.textSecondary)
								.frame(width: Size.iconTile, height: Size.iconTile)
						}
					}
				}
			}
		}
	}

	private func tile(_ entry: CalendarEntry) -> some View {
		IconTile(icon: model.icon(entry.billId, stored: entry.icon), name: entry.shownName)
			.overlay(alignment: .bottomTrailing) {
				if let glyph = CalendarGlyph(entry, contrast: contrast) {
					Image(systemName: glyph.symbol)
						.font(.text(.caption))
						.foregroundStyle(glyph.color)
						.frame(width: 12, height: 12)
						.background(Color.surfaceGrouped, in: .circle)
						.offset(x: 3, y: 3)
				}
			}
			.opacity(fade(entry))
			.contentShape(.rect)
			.simultaneousGesture(TapGesture().onEnded { open(entry) })
			.help(BillWords.calendarEntry(entry, format: model.format))
	}
}

private extension CalendarEntry {
	var needsYou: Bool { state == .missed || state == .due }
	var isDone: Bool { state == .paid || state == .received }
}

/// One entry of the selected day as a full card: that day's own amount, so the cards add up to its totals.
struct CalendarEntryCard: View {
	let entry: CalendarEntry
	let date: String
	let model: BillsModel
	let isFocused: Bool
	@Binding var paying: BillCard?

	private var id: String { "calendar.\(entry.key)" }
	private var bill: BillSummary? { model.bill(entry.billId) }
	private var isPaying: Binding<Bool> {
		Binding(get: { paying?.billId == entry.billId && paying?.divides == false }, set: { if !$0, paying?.billId == entry.billId { paying = nil } })
	}
	private var payable: BillCard? { entry.payable(on: date, in: model) }

	var body: some View {
		let look = BillLook(entry)
		VStack(alignment: .leading, spacing: Spacing.s1) {
			BillCardHead(billId: entry.billId, icon: entry.icon, name: entry.shownName, identifier: id, model: model, isDeleted: entry.deleted) { menu }
			BillMoney(figure: entry.amount, look: look, format: model.format, quiet: entry.isDone || entry.state == .paused, word: BillWords.calendarState(entry))
				.padding(.top, Spacing.s1)
			if let detail = BillWords.calendarDetail(entry, format: model.format) {
				Text(detail)
					.font(.text(.body))
					.foregroundStyle(.textSecondary)
					.fixedSize(horizontal: false, vertical: true)
			}
			if let problem = entry.isDone || entry.state == .paused ? model.problem(for: entry.billId) : model.cardProblem(for: entry.billId), paying?.billId != entry.billId {
				ProblemNote(text: problem)
			}
			Spacer(minLength: Spacing.s2)
			foot
		}
		.padding(Spacing.s4)
		.frame(maxWidth: .infinity, minHeight: BillCardView.minHeight - Spacing.s6, maxHeight: .infinity, alignment: .topLeading)
		.cardSurface(tone: look.tone)
		.overlay {
			RoundedRectangle(cornerRadius: Radius.section).strokeBorder(Color.focusRing, lineWidth: 2).opacity(isFocused ? 1 : 0)
		}
		.contentShape(.rect)
		.onTapGesture { edit() }
		.pageKeyPress(.return) {
			guard isFocused else { return .ignored }
			edit()
			return .handled
		}
		.pageKeyPress("p") {
			guard isFocused, let payable, !model.isReadOnly else { return .ignored }
			paying = payable
			return .handled
		}
		.contextMenu { menu }
		.accessibilityElement(children: .contain)
		.accessibilityLabel(BillWords.calendarEntry(entry, format: model.format))
		.accessibilityIdentifier(id)
	}

	private func edit() {
		guard let bill, bill.draft != nil, !model.isReadOnly else { return }
		Task { await model.edit(bill) }
	}

	@ViewBuilder private var foot: some View {
		if entry.filing == .scheduled, !entry.deleted {
			Button(BillWords.show(.automations)) { model.workspace.go(to: .screen(.automations)) }
				.cardFoot()
				.accessibilityIdentifier("\(id).automations")
		} else if let card = payable {
			if card.postsItself {
				AutoPostsLabel()
			} else {
				Button(BillWords.markPaidEllipsis(isIncome: card.receives)) { paying = card }
					.cardFoot()
					.disabled(model.isReadOnly)
					.accessibilityIdentifier("\(id).markPaid")
					.veritasPopover(isPresented: isPaying, arrowEdge: .bottom) {
						BillPayPopover(card: paying ?? card, model: model) { isPaying.wrappedValue = false }
					}
			}
		}
	}

	@ViewBuilder private var menu: some View {
		if let card = payable {
			BillActiveMenu(card: card, model: model, source: id, paying: $paying)
		} else if let bill {
			if entry.state == .upcoming, entry.amount.noAmountCount == 0 {
				BillAmountButton(source: id, billId: entry.billId, name: entry.shownName, date: date, amount: entry.amount.low, model: model)
					.disabled(model.isReadOnly)
				Divider()
			}
			BillStoppedMenu(bill: bill, model: model)
		}
	}
}

private extension View {
	func cardFoot() -> some View {
		buttonStyle(.ghost)
			.controlSize(.small)
			.fixedSize()
			.padding(.leading, -Spacing.s2)
			.frame(minHeight: Size.controlSmall)
	}
}

/// design/layouts.md, Bills calendar: double-clicking an empty part of a day starts a new bill due
/// then, even on a day that has bills. A double-click on one of its bills is that bill's, not a new one's.
struct CalendarClicks {
	private var entry: (day: String, at: Date)?

	mutating func clickedEntry(on day: String, at now: Date = .now) {
		entry = (day, now)
	}

	func startsBill(on day: String, at now: Date = .now, interval: TimeInterval = NSEvent.doubleClickInterval) -> Bool {
		guard let entry, entry.day == day else { return true }
		return now.timeIntervalSince(entry.at) > interval
	}
}
