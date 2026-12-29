import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Bills and paychecks: three figures and a card for each (BL-6, BL-7), or a
/// month of them by day (BL-8). Arrow keys move between the cards with a date
/// to come, Return opens one and P marks it paid (design/interaction.md).
struct BillsScreen: View {
	@Bindable var workspace: WorkspaceModel
	@State private var model: BillsModel
	@State private var calendar: BillCalendarModel
	@State private var showsCalendar: Bool
	@State private var paying: BillCard?
	@State private var selection: String?
	@AppStorage(BudgetPreferences.billsShowDetailsKey, store: AppPreferences.store) private var showsDetails = false
	@State private var width: CGFloat = 0
	@FocusState private var hasKeyFocus: Bool

	init(workspace: WorkspaceModel, model: BillsModel? = nil, calendar: BillCalendarModel? = nil, showsCalendar: Bool = false, paying: BillCard? = nil) {
		self.workspace = workspace
		_model = State(initialValue: model ?? BillsModel(workspace: workspace))
		_calendar = State(initialValue: calendar ?? BillCalendarModel(workspace: workspace))
		_showsCalendar = State(initialValue: showsCalendar)
		_paying = State(initialValue: paying)
	}

	static let cardWidth: CGFloat = 240

	var body: some View {
		ScrollViewReader { scroller in
			page(scroller)
		}
		.loads(!model.hasLoaded || (showsCalendar && !calendar.hasLoaded), failure: model.failure ?? (showsCalendar ? calendar.failure : nil), in: workspace) {
			await model.load()
			if showsCalendar { await calendar.load() }
		}
		.overlay {
			if isBare { emptyState.accessibilityIdentifier("bills.empty") }
		}
		.background(.surfaceWindow)
		.focusable(!showsCalendar)
		.focusEffectDisabled()
		.focused($hasKeyFocus)
		.restoresKeyFocus($hasKeyFocus)
		.onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow]) { press in
			guard paying == nil, !showsCalendar, press.modifiers.isDisjoint(with: BudgetKeys.chordKeys) else { return .ignored }
			moveSelection(press.key)
			return .handled
		}
		.onKeyPress(.return) {
			guard paying == nil, !showsCalendar, !model.isReadOnly, let bill = selection.flatMap(model.bill) else { return .ignored }
			Task { await model.edit(bill) }
			return .handled
		}
		.onKeyPress("p") {
			guard paying == nil, !showsCalendar, !model.isReadOnly, let card = selection.flatMap(model.card), card.wait != .paidOff else { return .ignored }
			paying = card
			return .handled
		}
		.toolbar {
			ToolbarItemGroup(placement: .primaryAction) {
				ToolbarSegments("View", selection: $showsCalendar, options: [(false, "List"), (true, "Calendar")])
					.accessibilityIdentifier("bills.view")
				MoreMenu(identifier: "bills.more") {
					Button(BillWords.new(.paycheck)) { start(.paycheck) }
						.disabled(model.isReadOnly)
						.accessibilityIdentifier("bills.newPaycheck")
					Divider()
					Toggle("Show Accounts and How Often", isOn: $showsDetails)
						.accessibilityIdentifier("bills.showDetails")
				}
			}
			ToolbarItem(placement: .primaryAction) {
				Button {
					start(.bill)
				} label: {
					Label(BillWords.new(.bill), systemImage: "plus")
				}
				.buttonStyle(.primary)
				.labelStyle(.titleAndIcon)
				.disabled(model.isReadOnly)
				.accessibilityIdentifier("bills.new")
			}
			.sharedBackgroundVisibility(.hidden)
			.visibilityPriority(.high)
		}
		.modifier(BillDialogs(model: model))
		.modifier(PayingFollowsCards(paying: $paying, model: model))
		.task(id: workspace.changeCount) { await model.load() }
		.task(id: CalendarAsk(isShown: showsCalendar, change: workspace.changeCount)) {
			if showsCalendar { await calendar.load() }
		}
		.onChange(of: workspace.pendingNewBill) { Task { await model.startNewIfAsked() } }
		.onChange(of: showsCalendar) { paying = nil }
		.onAppear { Task { @MainActor in hasKeyFocus = true } }
		.containerIdentifier("screen.bills")
	}

	private struct CalendarAsk: Equatable {
		let isShown: Bool
		let change: Int
	}

	/// Nothing filed here, and no scheduled transaction in the figures either.
	private var isBare: Bool {
		guard !showsCalendar, model.hasLoaded, model.failure == nil, model.isEmpty, let overview = model.overview else { return false }
		return overview.leftScheduled.count == 0 && overview.comingInScheduled.count == 0 && overview.paidScheduled.count == 0
	}

	private func start(_ filing: BillFiling) {
		Task { await model.startNew(filing) }
	}

	private func page(_ scroller: ScrollViewProxy) -> some View {
		PageScaffold(explainer: isBare ? nil : showsCalendar ? BillWords.calendarExplainer : BillWords.billsExplainer) {
			if !isBare, let overview = model.overview {
				BillsSummary(overview: overview, format: model.format) { workspace.go(to: .screen(.automations)) }
			}
		} sections: {
			if showsCalendar {
				if calendar.hasLoaded { BillCalendar(model: model, calendar: calendar, paying: $paying, scroller: scroller) }
			} else if model.isEmpty {
				if !isBare, model.hasLoaded { emptyState }
			} else if let overview = model.overview {
				lanes(overview)
			}
		}
		.onGeometryChange(for: CGFloat.self) { $0.size.width - 2 * Spacing.s5 } action: { width = $0 }
		.onChange(of: selection) {
			if let selection { Motion.perform(.fast) { scroller.scrollTo(Self.cardID(selection)) } }
		}
	}

	private static func cardID(_ billId: String) -> String { "card.\(billId)" }

	private var emptyState: some View {
		EmptyState(titles: DelightWords.Empty.billsTitles, symbol: Screen.bills.symbol, message: DelightWords.Empty.billsMessage) {
			Button(BillWords.new(.bill)) { start(.bill) }
				.buttonStyle(.primary)
				.disabled(model.isReadOnly)
				.accessibilityIdentifier("bills.empty.action")
			Button(BillWords.new(.paycheck)) { start(.paycheck) }
				.buttonStyle(.secondary)
				.disabled(model.isReadOnly)
				.accessibilityIdentifier("bills.empty.paycheck")
		}
	}

	@ViewBuilder private func lanes(_ overview: BillsOverview) -> some View {
		if !overview.needsYou.isEmpty {
			BillLane(BillWords.needsYou, id: "bills.needsYou", items: overview.needsYou, itemID: \.billId) { card($0) }
		}
		let undatedBills = overview.undated.filter { $0.filing == .bill }
		if !overview.comingUp.isEmpty || !undatedBills.isEmpty {
			BillLane(BillWords.comingUp, id: "bills.comingUp", items: Self.lane(overview.comingUp, undatedBills), itemID: \.id) { laneCard($0) }
		}
		let undatedPaychecks = overview.undated.filter { $0.filing == .paycheck }
		if !overview.paychecks.isEmpty || !undatedPaychecks.isEmpty {
			BillLane(BillWords.paychecks, id: "bills.paychecks", items: Self.lane(overview.paychecks, undatedPaychecks), itemID: \.id) {
				laneCard($0)
			} accessory: {
				Button(BillWords.new(.paycheck)) { start(.paycheck) }
					.buttonStyle(.ghost)
					.controlSize(.small)
					.disabled(model.isReadOnly)
					.accessibilityIdentifier("bills.paychecks.new")
			}
		}
		VStack(alignment: .leading, spacing: Spacing.s3) {
			if !overview.paidCards.isEmpty {
				CollapsedLane(title: BillWords.paidLane(overview.paidCards, month: overview.month), count: overview.paidCards.count, identifier: "bills.paidLane") {
					BillLane("", id: "bills.paidCards", items: overview.paidCards, itemID: \.billId) { PaidCardView(card: $0, model: model) }
				}
			}
			stopped(BillWords.paused, overview.paused, id: "bills.paused")
			stopped(BillWords.ended, overview.ended, id: "bills.ended")
			stopped(BillWords.endedPaychecks, overview.endedPaychecks, id: "bills.endedPaychecks")
		}
	}

	private enum LaneItem {
		case dated(BillCard)
		case undated(BillSummary)

		var id: String {
			switch self {
			case .dated(let card): card.billId
			case .undated(let bill): bill.id
			}
		}
	}

	private static func lane(_ cards: [BillCard], _ undated: [BillSummary]) -> [LaneItem] {
		cards.map(LaneItem.dated) + undated.map(LaneItem.undated)
	}

	@ViewBuilder private func laneCard(_ item: LaneItem) -> some View {
		switch item {
		case .dated(let card): self.card(card)
		case .undated(let bill): StoppedBillCard(bill: bill, model: model)
		}
	}

	@ViewBuilder private func stopped(_ title: String, _ bills: [BillSummary], id: String) -> some View {
		if !bills.isEmpty {
			CollapsedLane(title: title, count: bills.count, identifier: id) {
				BillLane("", id: "\(id).cards", items: bills, itemID: \.id) { StoppedBillCard(bill: $0, model: model) }
			}
		}
	}

	private func card(_ card: BillCard) -> some View {
		BillCardView(card: card, model: model, showsDetails: showsDetails, isSelected: selection == card.billId && hasKeyFocus, paying: $paying)
			.simultaneousGesture(TapGesture().onEnded { selection = card.billId })
			.id(Self.cardID(card.billId))
	}

	private func moveSelection(_ key: KeyEquivalent) {
		guard let overview = model.overview else { return }
		let steps = GridSteps(
			lanes: [overview.needsYou, overview.comingUp, overview.paychecks].map { $0.map(\.billId) },
			columns: BillLane<BillCard, BillCardView, EmptyView>.columns(in: width)
		)
		guard let next = steps.next(key, from: selection) else { return }
		selection = next
		let cards = overview.needsYou + overview.comingUp + overview.paychecks
		SelectionSpeech.say(cards.first { $0.billId == next }.map { BillCardView.spoken($0, model: model) })
	}
}

/// Where an arrow key goes in grids stacked under each other: left and right
/// through everything in order, up and down to the same column a row away.
struct GridSteps {
	let rows: [[String]]

	init(lanes: [[String]], columns: Int) {
		rows = lanes.flatMap { lane in
			stride(from: 0, to: lane.count, by: columns).map { Array(lane[$0..<min($0 + columns, lane.count)]) }
		}
	}

	func next(_ key: KeyEquivalent, from current: String?) -> String? {
		let all = rows.flatMap(\.self)
		guard let current, let index = all.firstIndex(of: current), let row = rows.firstIndex(where: { $0.contains(current) }), let column = rows[row].firstIndex(of: current) else {
			return key == .upArrow || key == .leftArrow ? all.last : all.first
		}
		return switch key {
		case .leftArrow: all[safe: index - 1]
		case .rightArrow: all[safe: index + 1]
		case .upArrow: rows[safe: row - 1].map { $0[min(column, $0.count - 1)] }
		default: rows[safe: row + 1].map { $0[min(column, $0.count - 1)] }
		}
	}
}

/// A titled grid of bill cards, as many across as fit, each card as tall as
/// the tallest in its row so the actions line up.
struct BillLane<Item, Card: View, Accessory: View>: View {
	let title: String
	let id: String
	let items: [Item]
	let itemID: KeyPath<Item, String>
	@ViewBuilder let card: (Item) -> Card
	let accessory: Accessory
	@State private var width: CGFloat = 0

	init(_ title: String, id: String, items: [Item], itemID: KeyPath<Item, String>, @ViewBuilder card: @escaping (Item) -> Card, @ViewBuilder accessory: () -> Accessory) {
		self.title = title
		self.id = id
		self.items = items
		self.itemID = itemID
		self.card = card
		self.accessory = accessory()
	}

	static func columns(in width: CGFloat) -> Int {
		max(1, Int((width + Spacing.s4) / (BillsScreen.cardWidth + Spacing.s4)))
	}

	private struct Row: Identifiable {
		let id: String
		let items: [Item]
	}

	private var rows: [Row] {
		let columns = Self.columns(in: width)
		return stride(from: 0, to: items.count, by: columns).map { start in
			Row(id: items[start][keyPath: itemID], items: Array(items[start..<min(start + columns, items.count)]))
		}
	}

	var body: some View {
		let columns = Self.columns(in: width)
		VStack(alignment: .leading, spacing: Spacing.s2) {
			if !title.isEmpty {
				HStack {
					SectionTitle(title)
					Spacer(minLength: Spacing.s3)
					accessory
				}
			}
			Grid(alignment: .topLeading, horizontalSpacing: Spacing.s4, verticalSpacing: Spacing.s4) {
				ForEach(rows) { row in
					GridRow {
						ForEach(row.items, id: itemID) { item in
							card(item)
						}
						ForEach(row.items.count..<columns, id: \.self) { _ in
							Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
						}
					}
				}
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
		}
		.accessibilityElement(children: .contain)
		.accessibilityIdentifier(id)
	}
}

extension BillLane where Accessory == EmptyView {
	init(_ title: String, id: String, items: [Item], itemID: KeyPath<Item, String>, @ViewBuilder card: @escaping (Item) -> Card) {
		self.init(title, id: id, items: items, itemID: itemID, card: card) { EmptyView() }
	}
}
