import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// The three figures and a card for each bill (BL-6), or the next 60 days by
/// month (R-BILL-1 to R-BILL-5). Arrow keys move between the cards that need
/// paying and Return opens Mark Paid (design/interaction.md).
struct BillsScreen: View {
	@Bindable var workspace: WorkspaceModel
	@State private var model: BillsModel
	@State private var showsTimeline: Bool
	@State private var paying: String?
	@State private var selection: String?
	@AppStorage(BudgetPreferences.billsShowDetailsKey, store: AppPreferences.store) private var showsDetails = false
	@FocusState private var hasKeyFocus: Bool

	init(workspace: WorkspaceModel, model: BillsModel? = nil, showsTimeline: Bool = false, paying: String? = nil) {
		self.workspace = workspace
		_model = State(initialValue: model ?? BillsModel(workspace: workspace))
		_showsTimeline = State(initialValue: showsTimeline)
		_paying = State(initialValue: paying)
	}

	static let cardWidth: CGFloat = 240

	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: Spacing.s6) {
				if showsTimeline {
					BillTimeline(model: model, showsDetails: showsDetails)
				} else if model.hasLoaded, model.bills.isEmpty {
					EmptyState(titles: DelightWords.Empty.billsTitles, symbol: "calendar", message: DelightWords.Empty.billsMessage) {
						Button("New Bill") { model.startNew() }
							.buttonStyle(.primary)
							.controlSize(.large)
							.disabled(model.isReadOnly)
							.accessibilityIdentifier("bills.empty.action")
					}
					.accessibilityIdentifier("bills.empty")
				} else {
					cards
				}
			}
			.padding(Spacing.s5)
			.frame(maxWidth: .infinity, alignment: .leading)
		}
		.overlay { if !model.hasLoaded { ScreenState(kind: .loading) } }
		.background(.surfaceWindow)
		.focusable()
		.focusEffectDisabled()
		.focused($hasKeyFocus)
		.restoresKeyFocus($hasKeyFocus)
		.onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow]) { press in
			guard paying == nil, !showsTimeline, press.modifiers.isDisjoint(with: BudgetKeys.chordKeys) else { return .ignored }
			moveSelection(by: press.key == .upArrow || press.key == .leftArrow ? -1 : 1)
			return .handled
		}
		.onKeyPress(.return) {
			guard paying == nil, !showsTimeline, !model.isReadOnly, let selection else { return .ignored }
			paying = selection
			return .handled
		}
		.toolbar {
			ToolbarItemGroup(placement: .primaryAction) {
				ToolbarSegments("View", selection: $showsTimeline, options: [(false, "List"), (true, "Timeline")])
					.accessibilityIdentifier("bills.view")
				MoreMenu(identifier: "bills.more") {
					Toggle("Show Accounts and Posting", isOn: $showsDetails)
						.accessibilityIdentifier("bills.showDetails")
				}
			}
			ToolbarItem(placement: .primaryAction) {
				Button {
					model.startNew()
				} label: {
					Label("New Bill", systemImage: "plus")
				}
				.buttonStyle(.primary)
				.labelStyle(.titleAndIcon)
				.disabled(model.isReadOnly)
				.accessibilityIdentifier("bills.new")
			}
			.sharedBackgroundVisibility(.hidden)
		}
		.takeover(isPresented: Binding(get: { model.editing != nil }, set: { if !$0 { model.cancelEditing() } }), size: .medium) {
			if let editing = model.editing {
				BillEditor(model: model, editing: editing)
			}
		}
		.task(id: workspace.changeCount) { await model.load() }
		.onChange(of: workspace.pendingNewBill) { model.startNewIfAsked() }
		.onAppear { Task { @MainActor in hasKeyFocus = true } }
		.containerIdentifier("screen.bills")
	}

	@ViewBuilder private var cards: some View {
		if let overview = model.overview {
			BillsSummary(overview: overview, format: model.format)
			Explainer("A bill is anything that repeats or comes due on a date. Marking one paid adds its transaction for you, and a date that passes with no payment linked to the bill shows as missed.")
			lane(BillWords.needsYou, id: "bills.needsYou", overview.needsYou)
			lane(BillWords.comingUp, id: "bills.comingUp", overview.comingUp)
			if !overview.paidCards.isEmpty {
				BillLane(BillWords.paidIn(month: overview.month), id: "bills.paidLane", items: overview.paidCards, itemID: \.billId) { card in
					PaidCardView(card: card, model: model)
				}
			}
		}
		if !model.pausedBills.isEmpty {
			BillLane(BillWords.paused, id: "bills.paused", items: model.pausedBills, itemID: \.id) { bill in
				StoppedBillCard(bill: bill, model: model)
			}
		}
		if !model.endedBills.isEmpty {
			EndedBills(bills: model.endedBills, model: model)
		}
	}

	@ViewBuilder private func lane(_ title: String, id: String, _ cards: [BillCard]) -> some View {
		if !cards.isEmpty {
			BillLane(title, id: id, items: cards, itemID: \.billId) { card in
				BillCardView(card: card, model: model, showsDetails: showsDetails, isSelected: selection == card.billId && hasKeyFocus, paying: $paying)
					.simultaneousGesture(TapGesture().onEnded { selection = card.billId })
			}
		}
	}

	private var payable: [String] {
		guard let overview = model.overview else { return [] }
		return (overview.needsYou + overview.comingUp).map(\.billId)
	}

	private func moveSelection(by step: Int) {
		let ids = payable
		guard !ids.isEmpty else { return }
		guard let current = selection.flatMap({ ids.firstIndex(of: $0) }) else {
			selection = step > 0 ? ids.first : ids.last
			return
		}
		selection = ids[min(max(current + step, 0), ids.count - 1)]
	}
}

/// A titled grid of bill cards, as many across as fit, each card as tall as
/// the tallest in its row so the actions line up.
struct BillLane<Item, Card: View>: View {
	let title: String
	let id: String
	let items: [Item]
	let itemID: KeyPath<Item, String>
	@ViewBuilder let card: (Item) -> Card
	@State private var width: CGFloat = 0

	init(_ title: String, id: String, items: [Item], itemID: KeyPath<Item, String>, @ViewBuilder card: @escaping (Item) -> Card) {
		self.title = title
		self.id = id
		self.items = items
		self.itemID = itemID
		self.card = card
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
				SectionTitle(title)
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

/// "about" in the text face before an estimate's figure, and income in its
/// own color with its icon.
struct BillAmountLabel: View {
	let amount: BillAmount
	let isIncome: Bool
	let format: MoneyFormat
	var weight: Font.Weight = .medium

	var body: some View {
		let words = BillWords.amount(amount, format: format)
		HStack(spacing: Spacing.s1) {
			if isIncome, let symbol = MoneyTone.income.symbol {
				Image(systemName: symbol)
					.imageScale(.small)
					.foregroundStyle(.moneyIncome)
			}
			if let qualifier = words.qualifier {
				Text(qualifier)
					.font(.text(.body))
					.foregroundStyle(.textSecondary)
			}
			Text(words.figures)
				.font(.figures(.body, weight: weight))
				.foregroundStyle(isIncome ? AnyShapeStyle(.moneyIncome) : AnyShapeStyle(.textPrimary))
		}
		.lineLimit(1)
	}

	static func words(_ amount: BillAmount, isIncome: Bool, format: MoneyFormat) -> String {
		let words = BillWords.amount(amount, format: format)
		return [isIncome ? "income" : nil, words.qualifier, words.figures].compactMap(\.self).joined(separator: " ")
	}
}
