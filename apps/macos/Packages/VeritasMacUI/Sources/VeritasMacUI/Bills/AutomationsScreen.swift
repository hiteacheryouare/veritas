import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// The transactions scheduled for later (BL-7): the ones that need you, the
/// ones to come, and the paused and finished ones closed under them. Rules is
/// this section's other page.
struct AutomationsScreen: View {
	let workspace: WorkspaceModel
	@State private var model: BillsModel
	@State private var paying: BillCard?

	init(workspace: WorkspaceModel, model: BillsModel? = nil) {
		self.workspace = workspace
		_model = State(initialValue: model ?? BillsModel(workspace: workspace, page: .automations))
	}

	private var isEmpty: Bool { model.hasLoaded && model.failure == nil && model.isEmpty }

	var body: some View {
		PageScaffold(explainer: isEmpty ? nil : BillWords.automationsExplainer) {
		} sections: {
			if let overview = model.automations {
				section(BillWords.needsYou, id: "automations.needsYou", overview.needsYou, needsYou: true)
				section(BillWords.comingUp, id: "automations.comingUp", overview.comingUp, undated: overview.undated)
				VStack(alignment: .leading, spacing: Spacing.s3) {
					stopped(BillWords.paused, overview.paused, id: "automations.paused")
					stopped(BillWords.finished, overview.finished, id: "automations.finished")
				}
			}
		}
		.loads(!model.hasLoaded, failure: model.failure, in: workspace) { await model.load() }
		.overlay {
			if isEmpty {
				EmptyState(titles: DelightWords.Empty.scheduledTitles, symbol: Screen.automations.symbol, message: DelightWords.Empty.scheduledMessage) {
					Button(BillWords.new(.scheduled), action: start)
						.buttonStyle(.primary)
						.disabled(model.isReadOnly)
						.accessibilityIdentifier("automations.empty.action")
				}
				.accessibilityIdentifier("automations.empty")
			}
		}
		.toolbar {
			ToolbarItem(placement: .primaryAction) {
				Button(action: start) {
					Label(BillWords.new(.scheduled), systemImage: "plus")
				}
				.buttonStyle(.primary)
				.labelStyle(.titleAndIcon)
				.disabled(model.isReadOnly)
				.accessibilityIdentifier("automations.new")
			}
			.sharedBackgroundVisibility(.hidden)
			.visibilityPriority(.high)
		}
		.modifier(BillDialogs(model: model))
		.modifier(PayingFollowsCards(paying: $paying, model: model))
		.task(id: workspace.changeCount) { await model.load() }
		.onChange(of: workspace.pendingNewBill) { Task { await model.startNewIfAsked() } }
		.containerIdentifier("screen.automations")
	}

	private func start() {
		Task { await model.startNew(.scheduled) }
	}

	@ViewBuilder private func section(_ title: String, id: String, _ cards: [BillCard], undated: [BillSummary] = [], needsYou: Bool = false) -> some View {
		if !cards.isEmpty || !undated.isEmpty {
			VStack(alignment: .leading, spacing: Spacing.s2) {
				SectionTitle(title)
				GroupedRows {
					ForEach(cards, id: \.billId) { card in
						ScheduledRow(card: card, model: model, needsYou: needsYou, paying: $paying)
						if card.billId != cards.last?.billId || !undated.isEmpty { divider }
					}
					ForEach(undated, id: \.id) { bill in
						StoppedRow(bill: bill, model: model)
						if bill.id != undated.last?.id { divider }
					}
				}
			}
			.containerIdentifier(id)
		}
	}

	@ViewBuilder private func stopped(_ title: String, _ bills: [BillSummary], id: String) -> some View {
		if !bills.isEmpty {
			CollapsedLane(title: title, count: bills.count, identifier: id) {
				GroupedRows {
					ForEach(bills, id: \.id) { bill in
						StoppedRow(bill: bill, model: model)
						if bill.id != bills.last?.id { divider }
					}
				}
			}
		}
	}

	private var divider: some View {
		Divider().padding(.leading, Spacing.s4 + Size.iconTile + Spacing.s3)
	}
}

/// A row's shape: its tile, its name over where it goes and when, its money, then its actions.
private struct AutomationRow<Money: View, Actions: View>: View {
	let billId: String
	let icon: String?
	let name: String
	let line: String
	let identifier: String
	let model: BillsModel
	var problem: String?
	@ViewBuilder let money: Money
	@ViewBuilder let actions: Actions

	static var height: CGFloat { 56 }

	var body: some View {
		HStack(spacing: Spacing.s3) {
			if model.isReadOnly {
				IconTile(icon: model.icon(billId, stored: icon), name: name)
			} else {
				IconTileButton(icon: model.icon(billId, stored: icon), name: name, identifier: "\(identifier).icon") { model.pickingIcon = billId }
			}
			VStack(alignment: .leading, spacing: Spacing.s0) {
				Text(name)
					.font(.text(.body, weight: .medium))
					.lineLimit(2)
					.help(name)
				Text(line)
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
					.fixedSize(horizontal: false, vertical: true)
				if let problem { ProblemNote(text: problem) }
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			money.layoutPriority(1)
			actions
		}
		.padding(.horizontal, Spacing.s4)
		.padding(.vertical, Spacing.s2)
		.frame(minHeight: Self.height)
		.contentShape(.rect)
		.accessibilityElement(children: .contain)
		.accessibilityLabel(name)
		.accessibilityIdentifier(identifier)
	}
}

private struct ScheduledRow: View {
	let card: BillCard
	let model: BillsModel
	let needsYou: Bool
	@Binding var paying: BillCard?
	@Environment(ToastCenter.self) private var toasts: ToastCenter?

	private var id: String { "scheduled.\(card.billId)" }
	private var bill: BillSummary? { model.bill(card.billId) }

	var body: some View {
		AutomationRow(
			billId: card.billId, icon: card.icon, name: card.shownName,
			line: BillWords.automationLine(card, route: bill.map(model.route), repeats: bill?.draft.map { BillWords.short($0.date) }, today: model.today, format: model.format),
			identifier: id, model: model, problem: paying?.billId == card.billId ? nil : model.cardProblem(for: card.billId)
		) {
			BillMoney(figure: card.amount, look: BillLook(card), format: model.format, size: .heading, word: needsYou ? BillWords.cardWord(card) : nil, showsState: needsYou)
				.fixedSize(horizontal: true, vertical: false)
		} actions: {
			if needsYou, card.posts {
				Button(BillWords.postToday) { post() }
					.buttonStyle(.ghost)
					.controlSize(.small)
					.fixedSize()
					.disabled(model.isReadOnly)
					.accessibilityIdentifier("\(id).postNow")
			}
			MoreMenu("More for \(card.shownName)", identifier: "\(id).more") { menu }
				.labelStyle(.iconOnly)
				.fixedSize()
				.amendsBill(from: id, in: model)
		}
		.onTapGesture { if let bill, bill.draft != nil, !model.isReadOnly { Task { await model.edit(bill) } } }
		.contextMenu { menu }
		.veritasPopover(isPresented: isPaying, arrowEdge: .bottom) {
			BillPayPopover(card: paying ?? card, model: model) { isPaying.wrappedValue = false }
		}
	}

	private var isPaying: Binding<Bool> {
		Binding(get: { paying?.billId == card.billId && paying?.divides == false }, set: { if !$0, paying?.billId == card.billId { paying = nil } })
	}

	private var menu: some View {
		BillActiveMenu(card: card, model: model, source: id, paying: $paying)
	}

	private func post() {
		guard !NSEvent.isRepeatClick() else { return }
		Task { await model.postOfferingUndo(card, datedToday: true, toasts: toasts) }
	}
}

/// Paused, finished, or with no date to come.
private struct StoppedRow: View {
	let bill: BillSummary
	let model: BillsModel

	private var amount: BillAmount? { bill.draft?.amount ?? bill.scheduledAmount.map { .exact(amount: $0) } }
	private var line: String {
		if bill.isEnded { return BillWords.finish(bill, format: model.format, today: model.today) }
		return [model.route(bill), bill.state == .active ? BillWords.noDate : bill.draft.map { BillWords.short($0.date) }].compactMap(\.self).joined(separator: " · ")
	}

	var body: some View {
		AutomationRow(billId: bill.id, icon: bill.icon, name: bill.shownName, line: line, identifier: "scheduled.\(bill.id)", model: model, problem: model.problem(for: bill.id)) {
			if !bill.isEnded, let amount {
				BillMoney(figure: BillFigure(stated: amount), look: .stopped, format: model.format, size: .heading, quiet: true)
					.fixedSize(horizontal: true, vertical: false)
			}
		} actions: {
			MoreMenu("More for \(bill.shownName)", identifier: "scheduled.\(bill.id).more") { BillStoppedMenu(bill: bill, model: model) }
				.labelStyle(.iconOnly)
				.fixedSize()
		}
		.onTapGesture { if bill.draft != nil, !model.isReadOnly { Task { await model.edit(bill) } } }
		.contextMenu { BillStoppedMenu(bill: bill, model: model) }
	}
}
