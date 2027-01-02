import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Every card a person carries, on one page (design/layouts.md §22): the figures that have a card
/// behind them, the cards by kind, and the used-up ones under a lane. The grid is one Tab stop.
struct WalletScreen: View {
	static let cardMinimum: CGFloat = 240

	/// The first cards on the page, or an empty one's fan. Twelve fill a large window.
	static func firstCards(in shelf: CardShelf) -> [CardArt] {
		guard let page = shelf.page else { return [] }
		guard !page.cards.isEmpty else { return WalletEmpty.fan.map { .design(id: $0.design, colorway: 0) } }
		return WalletModel.sections(of: page).flatMap(\.cards).prefix(12).map { CardArt($0, in: shelf) }
	}

	@Bindable var workspace: WorkspaceModel
	@State private var wallet: WalletModel
	@State private var width: CGFloat = 0
	@State private var putAway: WalletCard?
	@State private var removing: WalletCard?
	@State private var editing: TransactionEditorModel?
	@State private var moving: MoveMoneyModel?
	@State private var form: CardForm?
	@State private var menuRequests = 0
	@AppStorage(Celebrations.giftCardSpentKey, store: AppPreferences.store) private var postmarks = true
	/// When each card just used up was postmarked, and the ones whose notice is out.
	@State private var stamped: [String: Date] = [:]
	@State private var noticed: Set<String> = []
	@Environment(\.effectStarted) private var effectStarted
	@FocusState private var hasKeyFocus: Bool
	@Environment(\.cardFlight) private var flight
	@Environment(ToastCenter.self) private var toasts: ToastCenter?

	init(workspace: WorkspaceModel, wallet: WalletModel? = nil) {
		self.workspace = workspace
		_wallet = State(initialValue: wallet ?? WalletModel(workspace: workspace))
	}

	private var columns: Int {
		WalletModel.columns(in: width, minimum: Self.cardMinimum, spacing: Spacing.s4)
	}

	private var cells: CardReorder.Cells {
		let cell = (width - Spacing.s4 * CGFloat(columns - 1)) / CGFloat(columns)
		return CardReorder.Cells(columns: columns, size: CGSize(width: cell, height: cell / CardFace.shape), spacing: Spacing.s4)
	}

	var body: some View {
		ScrollViewReader { scroller in
			VStack(alignment: .leading, spacing: 0) {
				// As wide as the page's cards, which leave room for a scroll bar that's always shown.
				NoticeStack(notices)
					.frame(maxWidth: width > 0 ? width + 2 * Spacing.s5 : .infinity)
					.reportsFrame("wallet.notices")
				page
			}
			.onChange(of: wallet.selection) { _, card in
				if let card { Motion.perform(.settle) { scroller.scrollTo(card) } }
			}
		}
		.loads(wallet.page == nil, failure: wallet.failure, in: workspace) { await wallet.reload() }
		.overlay { if wallet.isEmpty, wallet.failure == nil { WalletEmpty(isReadOnly: wallet.isReadOnly) { form = .add(.gift) } } }
		.background(.surfaceWindow)
		.focusable()
		.focusEffectDisabled()
		.focused($hasKeyFocus)
		.restoresKeyFocus($hasKeyFocus)
		.defaultFocus($hasKeyFocus, true)
		.pageKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow], action: arrow)
		.pageKeyPress(keys: [.return]) { press in
			guard let card = wallet.selectedCard else { return .ignored }
			switch press.modifiers.intersection(BudgetKeys.chordKeys) {
			case []: open(card)
			case .control: menuRequests += 1
			default: return .ignored
			}
			return .handled
		}
		.toolbar { toolbar }
		.cardForms($form, in: wallet)
		.confirmsPuttingAway($putAway, in: wallet, updateBalance: { form = .money($0, .updateBalance) }) { putAway($0) }
		.confirmsRemoving($removing, secrets: workspace.cardSecrets) { remove($0) }
		.takeover(item: $editing, size: .medium) { TransactionSheet(model: $0) }
		.takeover(item: $moving, size: .medium) { MoveMoneySheet(model: $0) }
		.onChange(of: workspace.cards.justUsedUp, initial: true) { old, new in
			// The first look: they were used up somewhere else.
			guard old != new else { return noticed = new }
			noticed.formIntersection(new)
			for card in new.subtracting(old) { postmark(card) }
		}
		.onChange(of: workspace.pendingCardID, initial: true) { _, card in
			guard let card else { return }
			workspace.pendingCardID = nil
			wallet.selection = card
		}
		.onChange(of: workspace.cardRequest, initial: true) { _, request in
			switch request {
			case .add:
				form = .add(.gift)
			case .money(let id, let action):
				// A card with a page of its own opens the dialog there.
				guard let card = workspace.cards.card(id), wallet.destination(of: card) == nil else { return }
				form = .money(card, action)
			case nil: return
			}
			workspace.cardRequest = nil
		}
		.focusedSceneValue(\.cardMoney, CardMoneyActions(wallet.selectedCard, in: wallet) { form = .money($0, $1) })
		.onAppear { Task { @MainActor in hasKeyFocus = true } }
		.containerIdentifier("screen.wallet")
	}

	@ViewBuilder private var page: some View {
		let figures = wallet.figures.map { SummaryFigure(id: $0.id, label: $0.label, value: .figure(wallet.format.amount($0.amount))) }
		let explainer = wallet.explainsSetAsides ? WalletWords.explainer : nil
		if figures.isEmpty {
			PageScaffold(explainer: explainer, isUnderNotice: !notices.isEmpty) { EmptyView() } sections: { sections }
		} else {
			PageScaffold(explainer: explainer, isUnderNotice: !notices.isEmpty) {
				PageSummary(WalletWords.title, .even(figures))
			} sections: { sections }
		}
	}

	/// One for each card just used up, once its postmark has landed.
	private var notices: [NoticeItem] {
		workspace.cards.cards.filter { workspace.cards.justUsedUp.contains($0.id) && noticed.contains($0.id) }.map { card in
			NoticeItem(
				id: "wallet.usedUp.\(card.id)", kind: .success, message: WalletFormWords.usedAll(card.name),
				action: wallet.isReadOnly ? nil : Notice.Action(WalletWords.putAway, identifier: "wallet.usedUp.putAway") { putAway = card }
			) {
				Motion.perform(.leave) { workspace.cards.closeUsedUpNotice(card.id) }
			}
		}
	}

	@ViewBuilder private var sections: some View {
		ForEach(wallet.sections) { section in
			VStack(alignment: .leading, spacing: Spacing.s2) {
				SectionTitle(section.title)
				WalletGrid(cards: section.cards, wallet: wallet, cells: cells, hasKeyFocus: hasKeyFocus, menuRequests: menuRequests, stamped: postmarks ? stamped : nil, actions: actions, open: open)
			}
			.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
			.contentShape(.rect)
			.reportsFrame("wallet.\(section.kind)")
			.containerIdentifier("wallet.\(section.kind)") {
				Button(WalletWords.addCard) { form = .add(section.kind) }.disabled(wallet.isReadOnly)
			}
		}
		if !wallet.usedUp.isEmpty {
			CollapsedLane(title: WalletWords.usedUp, count: wallet.usedUp.count, identifier: "wallet.usedUp", isShown: $wallet.showsUsedUp) {
				WalletGrid(cards: wallet.usedUp, wallet: wallet, cells: cells, hasKeyFocus: hasKeyFocus, menuRequests: menuRequests, stamped: postmarks ? stamped : nil, actions: actions, open: open)
			}
			.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
		}
	}

	@ToolbarContentBuilder private var toolbar: some ToolbarContent {
		if !wallet.usedUp.isEmpty || workspace.cardSecrets.hasPassword {
			ToolbarItem(placement: .primaryAction) {
				MoreMenu(identifier: "wallet.more") {
					passwordItems
					if !wallet.usedUp.isEmpty {
						Toggle(WalletWords.showUsedUp, isOn: Binding(get: { wallet.showsUsedUp }, set: { shown in
							Motion.perform(shown ? .settle : .leave) { wallet.showsUsedUp = shown }
						}))
						.accessibilityIdentifier("wallet.showUsedUp")
					}
				}
			}
		}
		if !wallet.isEmpty {
			ToolbarItem(placement: .primaryAction) {
				Button {
					form = .add(.gift)
				} label: {
					Label(WalletWords.addCard, systemImage: "plus")
				}
				.labelStyle(.titleAndIcon)
				.buttonStyle(.primary)
				.disabled(wallet.isReadOnly)
				.accessibilityIdentifier("wallet.add")
			}
			.sharedBackgroundVisibility(.hidden)
			.visibilityPriority(.high)
		}
	}

	private var actions: WalletCardActions {
		WalletCardActions(
			money: { form = .money($0, $1) },
			addTransaction: { card in editing = card.account.map { TransactionEditorModel(workspace: workspace, accountID: $0.id) } },
			moveMoney: { moving = wallet.moveMoney($0) },
			changeDesign: { form = .design($0) },
			edit: { form = .edit($0) },
			copy: { card, field in Task { await workspace.copyCardDetail(field, of: card.id, toasts: toasts, fromMenu: true) } },
			putAway: { putAway = $0 },
			bringBack: { card in Task { if await wallet.bringBack(card) { toasts?.offerUndo(WalletWords.broughtBack(card.name), in: workspace) } } },
			remove: { card in
				let secrets = workspace.cardSecrets
				if secrets.has(.number, on: card.id) || secrets.has(.pin, on: card.id) { removing = card } else { remove(card) }
			}
		)
	}

	@ViewBuilder private var passwordItems: some View {
		if workspace.cardSecrets.hasPassword {
			Button(WalletWords.changePassword) { workspace.cardSecrets.changePassword() }
				.disabled(wallet.isReadOnly)
				.accessibilityIdentifier("wallet.changePassword")
			LockCardDetails(secrets: workspace.cardSecrets)
			if !wallet.usedUp.isEmpty { Divider() }
		}
	}

	private func remove(_ card: WalletCard) {
		Task { if await wallet.remove(card) { toasts?.offerUndo(WalletWords.removed(card.name), in: workspace) } }
	}

	private func putAway(_ card: WalletCard) {
		Task {
			if await wallet.putAway(card) { toasts?.offerUndo(WalletWords.didPutAway(card.name, deletes: card.isDeletedWhenPutAway), in: workspace) }
		}
	}

	private func open(_ card: WalletCard) {
		wallet.selection = card.id
		hasKeyFocus = true
		guard let destination = wallet.destination(of: card) else {
			form = .details(card)
			return
		}
		if card.kind == .gift || card.kind == .transit { flight?.open(CardFlight.Card(card, in: workspace)) }
		workspace.go(to: destination, arrival: .drill)
	}

	private func postmark(_ card: String) {
		wallet.selection = card
		if postmarks {
			stamped[card] = .now
			effectStarted?(.cardSpent)
		}
		Task {
			if postmarks { try? await Task.sleep(for: .seconds(Postmark.length * Motion.timeScale)) }
			Motion.perform(.settle) { _ = noticed.insert(card) }
		}
	}

	private func arrow(_ press: KeyPress) -> KeyPress.Result {
		if press.modifiers.isSuperset(of: [.command, .option]), press.modifiers.isDisjoint(with: [.shift, .control]) {
			guard press.key == .leftArrow || press.key == .rightArrow, let card = wallet.selectedCard else { return .ignored }
			Task { await wallet.move(card, by: press.key == .leftArrow ? -1 : 1) }
			return .handled
		}
		let moves: [KeyEquivalent: WalletModel.Move] = [.leftArrow: .left, .rightArrow: .right, .upArrow: .up, .downArrow: .down]
		guard press.modifiers.isDisjoint(with: BudgetKeys.chordKeys), let move = moves[press.key] else { return .ignored }
		wallet.moveSelection(move, columns: columns)
		SelectionSpeech.say(wallet.selectedCard.map { wallet.words($0).spoken })
		return .handled
	}
}

/// The cards of one kind, which make room for one being dragged.
private struct WalletGrid: View {
	let cards: [WalletCard]
	let wallet: WalletModel
	let cells: CardReorder.Cells
	let hasKeyFocus: Bool
	let menuRequests: Int
	/// When cards were postmarked on this visit. `nil` with postmarks off.
	let stamped: [String: Date]?
	let actions: WalletCardActions
	let open: (WalletCard) -> Void
	@State private var reorder: CardReorder?
	@Environment(\.cardFlight) private var flight

	private var ids: [String] { cards.map(\.id) }
	/// A saved drop has a new order, and the grid is already in it.
	private var current: CardReorder? { reorder?.ids == ids ? reorder : nil }

	var body: some View {
		LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Spacing.s4, alignment: .top), count: cells.columns), spacing: Spacing.s4) {
			ForEach(cards) { card in
				let isDragged = current?.id == card.id
				WalletCardTile(
					card: card, words: wallet.words(card), art: CardArt(card, in: wallet.workspace.cards), isSelected: wallet.selection == card.id, hasKeyFocus: hasKeyFocus, menuRequests: menuRequests, isDragged: isDragged,
					postmark: stamped.flatMap { card.postmark(landing: $0[card.id]) },
					open: { open(card) }, drag: { drag(card, $0, ended: $1) }
				) {
					WalletCardMenu(card: card, wallet: wallet, actions: actions)
				}
				.offset(current?.offset(of: card.id, in: cells) ?? .zero)
				.motion(.settle, value: place(of: card))
				.zIndex(isDragged ? 1 : 0)
				.opacity(flight?.isAway(card.id) == true ? 0 : 1)
				.reportsCardFrame(when: cells.size.width > 0) { flight?.slot(card.id, at: $0) }
				.id(card.id)
			}
		}
	}

	/// The same number before and after a saved drop, so the new order arrives without a second move.
	private func place(of card: WalletCard) -> Int {
		guard let current else { return ids.firstIndex(of: card.id) ?? 0 }
		return current.id == card.id && !current.isReleased ? -1 : current.place(of: card.id, in: cells)
	}

	private func drag(_ card: WalletCard, _ translation: CGSize, ended: Bool) {
		guard !wallet.isReadOnly, cards.count > 1 else { return }
		var next = current ?? CardReorder(ids: ids, id: card.id)
		next.translation = translation
		reorder = next
		guard ended else { return }
		let target = cards[next.target(in: cells)]
		reorder?.isReleased = true
		Task {
			_ = await wallet.drop(card.id, on: target)
			reorder = nil
		}
	}
}

/// Three cards from the picker, fanned by hand, so the first thing someone sees is what they can have.
struct WalletEmpty: View {
	static let fan: [(design: String, angle: Double)] = [("tortoise", -13), ("coffee", 0), ("harbor", 13)]
	private static let cardWidth: CGFloat = 232
	let isReadOnly: Bool
	let add: () -> Void

	var body: some View {
		VStack(spacing: Spacing.s5) {
			ZStack {
				ForEach(Self.fan, id: \.design) { card in
					CardFace(.design(id: card.design, colorway: 0), strip: .art)
						.frame(width: Self.cardWidth)
						.rotationEffect(.degrees(card.angle), anchor: UnitPoint(x: 0.5, y: 2.4))
						.offset(y: card.angle == 0 ? -Spacing.s5 : 0)
						.zIndex(card.angle == 0 ? 1 : 0)
				}
			}
			.padding(.bottom, Spacing.s6)
			.accessibilityHidden(true)
			VStack(spacing: Spacing.s2) {
				Text(WalletWords.emptyTitle)
					.font(.text(.heading, weight: .semibold))
					.foregroundStyle(.textPrimary)
					.accessibilityAddTraits(.isHeader)
				Text(WalletWords.emptyMessage)
					.font(.text(.body))
					.foregroundStyle(.textSecondary)
					.multilineTextAlignment(.center)
					.frame(maxWidth: Size.dialogSmall)
			}
			Button(WalletWords.addCard, action: add)
				.buttonStyle(.primary)
				.disabled(isReadOnly)
				.accessibilityIdentifier("wallet.empty.add")
		}
		.padding(Spacing.s6)
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.containerIdentifier("wallet.empty")
	}
}
