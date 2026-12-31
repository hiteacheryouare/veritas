import AppKit
import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// The sections in the order Settings gives them, Accounts with their balances,
/// with Settings kept at the bottom. A section row drags to a new place, and
/// the order it lands in is the one Settings › Sidebar shows. An open account
/// drags within its group, and the budget keeps the order it lands in.
///
/// A native sidebar list, so arrows, type-select, Home and End, Page keys,
/// scrolling to the selection, one Tab stop and VoiceOver's rows are the
/// system's. Its highlight is not: the system's follows the accent, and with a
/// light accent it put white text on light grey. The list's table draws no
/// highlight, and the current row draws the neutral `surface-selected` fill
/// with primary text instead, whatever accent the app has.
struct SidebarView: View {
	@Bindable var model: WorkspaceModel
	@State private var typing: AccountTypeModel?
	@State private var wallet: WalletModel
	@State private var cardForm: CardForm?
	@State private var puttingAway: WalletCard?
	@Environment(ToastCenter.self) private var toasts: ToastCenter?
	/// The pinned row that was clicked, while its destination is still the page.
	/// A pinned account is also in the account list, so the list needs to know
	/// which of the two rows holds the selection.
	@State private var pinSelection: Pin?
	@State private var pinned: [PinnedItem] = []
	@AppStorage(SidebarLayout.orderKey, store: AppPreferences.store) private var order = ""
	@AppStorage(SidebarLayout.hiddenKey, store: AppPreferences.store) private var hidden = ""

	init(model: WorkspaceModel) {
		self.model = model
		_wallet = State(initialValue: WalletModel(workspace: model))
	}

	private var layout: SidebarLayout { SidebarLayout(order: order, hidden: hidden, startScreen: "") }

	/// One item per row, so a drag's offsets name rows. Section rows and open accounts move.
	private var lines: [SidebarLine] {
		layout.entries.flatMap { entry -> [SidebarLine] in
			switch entry {
			case .section(let screen): [.section(screen)]
			case .combinedRegisters: CombinedRegister.allCases.map(SidebarLine.combined)
			case .accountGroups:
				(model.overview?.accountGroups ?? []).flatMap { group in
					[SidebarLine.group(group)] + group.accounts.map(SidebarLine.account)
				}
			}
		}
	}

	/// The pinned row that holds the highlight: the one clicked, while the page
	/// is still its own. A page reached any other way is marked in its own row.
	private var activePin: Pin? {
		guard let pinSelection, pinSelection.destination == model.destination else { return nil }
		return pinSelection
	}

	/// What the main rows mark as current. While a pinned row has the highlight,
	/// none of them does, so one click never marks two rows.
	private var listCurrent: Destination? {
		activePin == nil ? model.destination : nil
	}

	private var selection: Binding<SidebarRow?> {
		Binding(
			get: {
				if let activePin { return .pinned(activePin) }
				return .destination(model.destination)
			},
			set: { row in
				switch row {
				case .pinned(let pin):
					pinSelection = pin
					model.go(to: pin.destination)
				case .destination(.screen(let section)):
					pinSelection = nil
					model.open(section: section)
				case .destination(let destination):
					pinSelection = nil
					model.go(to: destination)
				case nil:
					break
				}
			}
		)
	}

	private func waiting(on screen: Screen) -> Int {
		switch screen {
		case .magicMoney: model.pendingProposalChanges
		case .accounts: Int(model.interest?.waiting ?? 0)
		default: 0
		}
	}

	var body: some View {
		List(selection: selection) {
			ForEach(lines) { line in
				switch line {
				case .section(let screen):
					SectionRow(screen: screen, current: listCurrent, badge: waiting(on: screen), layout: layout, arrange: arrange)
				case .combined(let register):
					CombinedRegisterRow(register: register, isCurrent: listCurrent == .combined(register))
						.tag(SidebarRow.destination(.combined(register)))
						.task(id: model.changeCount) { await model.preloadRegisterTotals(register.scope) }
						.moveDisabled(true)
				case .group(let group):
					SidebarGroupHeader(name: group.name)
						.moveDisabled(true)
				case .account(let account):
					SidebarAccountRow(account: account, format: model.format, shown: model.identities.shown(forAccount: account.id, name: account.name), card: model.identities.isChosen(account: account.id) ? nil : model.cards.face(forAccount: account.id).map { CardArt($0, in: model.cards) }, isCurrent: listCurrent == .account(id: account.id))
						.tag(SidebarRow.destination(.account(id: account.id)))
						.contextMenu {
							if let card = model.cards.card(forAccount: account.id) {
								WalletCardMenu(card: card, wallet: wallet, actions: cardActions)
								Divider()
							} else {
								Button("Account Type…") { typing = AccountTypeModel(workspace: model, accountID: account.id) }
							}
							PinMenuButton(model: model, pin: .account(id: account.id))
						}
						.moveDisabled(account.isInactive || model.readOnly != nil)
				}
			}
			.onMove { source, destination in
				let lines = lines
				guard let from = source.first else { return }
				if case .account(let account) = lines[from] {
					place(account, at: destination, in: lines)
					return
				}
				guard case .section(let screen) = lines[from] else { return }
				let target = lines[destination...].lazy.compactMap { line -> Screen? in
					if case .section(let next) = line, next != screen { return next }
					return nil
				}.first
				arrange { $0.place(screen, before: target) }
			}
			if !pinned.isEmpty {
				PinnedRows(items: pinned, selected: activePin, model: model)
			}
		}
		.listStyle(.sidebar)
		.sharesSidebarBalanceColumn((model.overview?.accountGroups ?? []).flatMap(\.accounts).map { model.format.amount($0.balance) })
		.takeover(item: $typing, size: .medium) { AccountTypeSheet(model: $0) }
		.cardForms($cardForm, in: wallet)
		.confirmsPuttingAway($puttingAway, in: wallet, updateBalance: { cardForm = .money($0, .updateBalance) }) { card in
			Task { if await wallet.putAway(card) { toasts?.offerUndo(WalletWords.didPutAway(card.name, deletes: card.isDeletedWhenPutAway), in: model) } }
		}
		.background(NoSystemHighlight())
		.task(id: PinnedKey(pins: model.pins, changeCount: model.changeCount, cardTitles: model.cardTitlesRevision, directory: model.overview?.document)) {
			let items = await model.pinnedItems()
			if items != pinned { pinned = items }
		}
		.safeAreaBar(edge: .top, spacing: 0) {
			SeasonalReader(model: model) { seasonal in
				SeasonalHeader(state: seasonal) {
					VStack(alignment: .leading, spacing: Spacing.s2) {
						SidebarLockup(seasonal: seasonal)
							.keepsSnowClear("lockup")
						VStack(alignment: .leading, spacing: Spacing.s0) {
							BudgetSwitcher(model: model)
							if model.readOnly != nil {
								Button(EnvelopeWords.readOnlyLine) { model.dismissals.restore(WorkspaceView.readOnlyNotice) }
									.buttonStyle(.plain)
									.font(.text(.caption))
									.foregroundStyle(.textSecondary)
									.help(model.readOnlyNotice?.message ?? "")
									.keepsSnowClear("readOnly")
									.accessibilityIdentifier("sidebar.readOnly")
							}
							if let age = seasonal.budgetAge {
								Text(SeasonalWords.birthday(age))
									.font(.text(.caption))
									.foregroundStyle(.textSecondary)
									.keepsSnowClear("birthday")
									.accessibilityIdentifier("sidebar.birthday")
									.motionTransition(.fade)
							}
						}
						.motion(.fast, value: seasonal.budgetAge)
					}
					.padding(.horizontal, Spacing.s4)
					.padding(.vertical, Spacing.s2)
					.frame(maxWidth: .infinity, alignment: .leading)
				}
				.clipped()
			}
		}
		.safeAreaBar(edge: .bottom, spacing: 0) {
			SettingsRow(isCurrent: model.isSettingsShown) {
				model.go(to: .screen(.settings))
			}
			.padding(.top, Spacing.s2)
		}
		.scrollEdgeEffectStyle(.soft, for: .top)
		.scrollEdgeEffectStyle(.hard, for: .bottom)
	}

	private var cardActions: WalletCardActions {
		WalletCardActions(
			money: { cardForm = .money($0, $1) },
			changeDesign: { cardForm = .design($0) },
			edit: { cardForm = .edit($0) },
			copy: { card, field in Task { await model.copyCardDetail(field, of: card.id, toasts: toasts, fromMenu: true) } },
			putAway: { puttingAway = $0 },
			bringBack: { card in Task { if await wallet.bringBack(card) { toasts?.offerUndo(WalletWords.broughtBack(card.name), in: model) } } }
		)
	}

	/// An account stays in its own group: a drop anywhere else leaves it where it was.
	private func place(_ account: SidebarAccount, at destination: Int, in lines: [SidebarLine]) {
		guard let header = lines.lastIndex(where: { line in
			if case .group(let group) = line { return group.accounts.contains(account) }
			return false
		}), case .group(let group) = lines[header], let drop = group.drop(account.id, at: destination - header - 1) else { return }
		if model.cards.card(forAccount: account.id) != nil {
			Task { await wallet.place(account: account.id, before: drop.before) }
			return
		}
		let accounts = AccountsModel(workspace: model)
		Task { await accounts.place(account.id, after: drop.after, before: drop.before) }
	}

	/// Changes the section order or what's hidden, in the preference Settings › Sidebar writes too.
	private func arrange(_ change: (inout SidebarLayout) -> Void) {
		var stored = SidebarLayout.stored()
		change(&stored)
		Motion.perform(.settle) { stored.save() }
	}
}

/// One row of the sidebar's main list.
private enum SidebarLine: Hashable, Identifiable {
	case section(Screen)
	case combined(CombinedRegister)
	case group(SidebarGroup)
	case account(SidebarAccount)

	var id: String {
		switch self {
		case .section(let screen): "section.\(screen.rawValue)"
		case .combined(let register): "combined.\(register.rawValue)"
		case .group(let group): "group.\(group.id)"
		case .account(let account): "account.\(account.id)"
		}
	}
}

/// What the sidebar's list selects: a row in the main list, or one under Pinned.
/// A pinned account shares its destination with the account's own row, so the
/// two can't share a tag.
private enum SidebarRow: Hashable {
	case destination(Destination)
	case pinned(Pin)
}

/// What the pinned names are read for again.
private struct PinnedKey: Hashable {
	let pins: [Pin]
	let changeCount: Int
	let cardTitles: Int
	let directory: URL?
}

/// The current row's fill: neutral, inset like the system's highlight. A sidebar
/// list on macOS 27 doesn't draw `listRowBackground`, so the row's own content draws it.
private struct CurrentRowFill: ViewModifier {
	let isCurrent: Bool

	func body(content: Content) -> some View {
		content
			.frame(maxWidth: .infinity, alignment: .leading)
			.background {
				if isCurrent {
					RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
						.fill(.surfaceSelected)
						.padding(.horizontal, -Spacing.s2)
						.padding(.vertical, -Spacing.s1)
				}
			}
	}
}

/// Finds the list's own table and turns its highlight off, so only
/// `CurrentRowFill` marks the current row. Selection itself, and every key and
/// accessibility behaviour that comes with it, stays the table's.
struct NoSystemHighlight: NSViewRepresentable {
	func makeNSView(context: Context) -> NSView { Finder() }
	func updateNSView(_ view: NSView, context: Context) {
		(view as? Finder)?.apply()
	}

	/// Sits behind the List, so it has the List's frame. It accepts only a table
	/// whose scroll view spans exactly the List's columns and covers its frame
	/// (the scroll view also runs under the pinned Settings row), so a screen's
	/// table, such as the register, is never touched. Until the List's table
	/// exists it does nothing, and tries again on the next layout pass or update.
	/// Once found, the table is kept until it leaves the view tree or stops matching.
	final class Finder: NSView {
		private weak var table: NSTableView?

		override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			apply()
			DispatchQueue.main.async { [weak self] in self?.apply() }
		}

		override func layout() {
			super.layout()
			apply()
		}

		func apply() {
			guard let table = listTable(), table.selectionHighlightStyle != .none else { return }
			table.selectionHighlightStyle = .none
		}

		func listTable() -> NSTableView? {
			guard !bounds.isEmpty, !isHiddenOrHasHiddenAncestor else { return nil }
			let root = window?.contentView ?? Self.root(of: self)
			let mine = convert(bounds, to: nil)
			if let table, table.isDescendant(of: root), Self.table(table, spans: mine) { return table }
			table = Self.tables(in: root).first { Self.table($0, spans: mine) }
			return table
		}

		private static func table(_ table: NSTableView, spans list: CGRect) -> Bool {
			guard let scroll = table.enclosingScrollView, !scroll.isHiddenOrHasHiddenAncestor else { return false }
			let theirs = scroll.convert(scroll.bounds, to: nil)
			return !theirs.isEmpty
				&& abs(theirs.minX - list.minX) <= 1 && abs(theirs.width - list.width) <= 1
				&& theirs.insetBy(dx: -1, dy: -1).contains(list)
		}

		private static func root(of view: NSView) -> NSView {
			var top = view
			while let parent = top.superview { top = parent }
			return top
		}

		private static func tables(in view: NSView) -> [NSTableView] {
			(view as? NSTableView).map { [$0] } ?? view.subviews.flatMap(tables)
		}
	}
}

private struct SectionRow: View {
	let screen: Screen
	let current: Destination?
	var badge = 0
	let layout: SidebarLayout
	let arrange: ((inout SidebarLayout) -> Void) -> Void

	/// The row marks its own screen and the pages that belong to it, such as
	/// Net Profit under Reports. An account is marked in the account list.
	private var isCurrent: Bool {
		guard let current else { return false }
		return current == .screen(screen) || (screen != .accounts && current.marksSectionRow && current.section == screen)
	}

	var body: some View {
		HStack(spacing: 0) {
			Label(screen.title, systemImage: screen.symbol)
				.labelStyle(SidebarIconLabelStyle())
				.foregroundStyle(Color.textPrimary)
				.fontWeight(isCurrent ? .medium : .regular)
			if badge > 0 {
				Spacer(minLength: Spacing.s2)
				Text(badge, format: .number)
					.monospacedDigit()
					.foregroundStyle(Color.textSecondary)
			}
		}
		.accessibilityElement(children: .combine)
		.modifier(CurrentRowFill(isCurrent: isCurrent))
		.tag(SidebarRow.destination(.screen(screen)))
		.contextMenu {
			Button("Move Up") { arrange { $0.moveVisible(screen, by: -1) } }
				.disabled(!layout.canMoveVisible(screen, by: -1))
			Button("Move Down") { arrange { $0.moveVisible(screen, by: 1) } }
				.disabled(!layout.canMoveVisible(screen, by: 1))
			Divider()
			Button("Hide from Sidebar") { arrange { $0.setHidden(screen, true) } }
				.disabled(layout.visible.count <= 1)
		}
		.accessibilityAction(named: "Move Up") { arrange { $0.moveVisible(screen, by: -1) } }
		.accessibilityAction(named: "Move Down") { arrange { $0.moveVisible(screen, by: 1) } }
		.accessibilityIdentifier("sidebar.\(screen.rawValue)")
	}
}

/// A sidebar row's icon in `text-secondary`, drawn by the row itself
/// (design/system.md, Sidebar rows). The list's automatic sidebar tint follows
/// the window's key state, and while Mission Control scales the window it
/// resolved to nothing on alternate frames, so the icons flickered (grievance 10).
struct SidebarIconLabelStyle: LabelStyle {
	func makeBody(configuration: Configuration) -> some View {
		HStack(spacing: Spacing.s2) {
			configuration.icon
				.symbolRenderingMode(.monochrome)
				.foregroundStyle(Color.textSecondary)
				.frame(width: 18)
				.accessibilityHidden(true)
			configuration.title
		}
	}
}

/// All accounts, On budget and Off budget, under Accounts.
private struct CombinedRegisterRow: View {
	let register: CombinedRegister
	let isCurrent: Bool

	private var symbol: String {
		switch register {
		case .all: "tray.2"
		case .onBudget: "banknote"
		case .offBudget: "chart.line.uptrend.xyaxis"
		}
	}

	var body: some View {
		HStack(spacing: Spacing.s2) {
			Image(systemName: symbol)
				.frame(width: 18)
				.foregroundStyle(Color.textSecondary)
				.accessibilityHidden(true)
			Text(register.title)
				.foregroundStyle(isCurrent ? Color.textPrimary : Color.textSecondary)
		}
		.fontWeight(isCurrent ? .medium : .regular)
		.padding(.leading, 26)
		.modifier(CurrentRowFill(isCurrent: isCurrent))
		.accessibilityElement(children: .combine)
		.accessibilityIdentifier("sidebar.combined.\(register.rawValue)")
	}
}

/// The Pinned section: reports, accounts and goals the user chose to keep
/// close, in the order they dragged them to. It appears with the first pin.
private struct PinnedRows: View {
	let items: [PinnedItem]
	let selected: Pin?
	let model: WorkspaceModel

	var body: some View {
		Section {
			ForEach(items) { item in
				PinnedRow(item: item, isCurrent: selected == item.pin)
					.tag(SidebarRow.pinned(item.pin))
					.contextMenu {
						PinMenuButton(model: model, pin: item.pin)
						Divider()
						Button("Move Up") { model.movePin(item.pin, by: -1, among: items.map(\.pin)) }
							.disabled(item.id == items.first?.id || model.readOnly != nil)
						Button("Move Down") { model.movePin(item.pin, by: 1, among: items.map(\.pin)) }
							.disabled(item.id == items.last?.id || model.readOnly != nil)
					}
			}
			.onMove(perform: model.readOnly == nil ? { source, destination in
				var order = items.map(\.pin)
				order.move(fromOffsets: source, toOffset: destination)
				model.reorderPins(order)
			} : nil)
		} header: {
			Text("Pinned")
				.accessibilityIdentifier("sidebar.pinned")
		}
	}
}

private struct PinnedRow: View {
	let item: PinnedItem
	let isCurrent: Bool

	private var symbol: String {
		switch item.pin {
		case .report: "chart.bar"
		case .account: "building.columns"
		case .goal: "target"
		}
	}

	var body: some View {
		Label(item.title, systemImage: symbol)
			.labelStyle(SidebarIconLabelStyle())
			.foregroundStyle(Color.textPrimary)
			.lineLimit(1)
			.fontWeight(isCurrent ? .medium : .regular)
			.modifier(CurrentRowFill(isCurrent: isCurrent))
			.accessibilityIdentifier("sidebar.pinned.\(Self.identifier(item.pin))")
	}

	static func identifier(_ pin: Pin) -> String {
		switch pin {
		case .report(let report): "report.\(report.rawValue)"
		case .account(let id): "account.\(id)"
		case .goal(let id): "goal.\(id)"
		}
	}
}

/// "Pin to Sidebar" or "Unpin", for anything that can be pinned.
struct PinMenuButton: View {
	let model: WorkspaceModel
	let pin: Pin

	var body: some View {
		let isPinned = model.isPinned(pin)
		Button(isPinned ? "Unpin" : "Pin to Sidebar") {
			model.togglePin(pin)
		}
		.disabled(model.readOnly != nil)
		.accessibilityIdentifier(isPinned ? "unpin" : "pin")
	}
}

private struct SidebarGroupHeader: View {
	let name: String

	var body: some View {
		Text(name)
			.font(.text(.caption, weight: .semibold))
			.foregroundStyle(.textTertiary)
			.padding(.leading, 26)
			.padding(.top, Spacing.s1)
			.selectionDisabled()
			.accessibilityAddTraits(.isHeader)
	}
}

extension EnvironmentValues {
	/// The widest balance in the sidebar, which every account row keeps room for.
	@Entry var sidebarBalanceColumn: CGFloat?
}

extension View {
	/// Measures the widest of `balances` and gives every account row inside that
	/// width for its balance, so the rows give up their tile and name together,
	/// as the Accounts screen's figures share one column.
	func sharesSidebarBalanceColumn(_ balances: [String]) -> some View {
		modifier(SidebarBalanceColumn(balances: Array(Set(balances)).sorted()))
	}
}

private struct SidebarBalanceColumn: ViewModifier {
	let balances: [String]
	@State private var width: CGFloat?

	func body(content: Content) -> some View {
		content
			.environment(\.sidebarBalanceColumn, width)
			.background {
				ZStack {
					ForEach(balances, id: \.self) { balance in
						Text(balance).font(.figures(.body)).fontWeight(.medium).fixedSize()
					}
				}
				.hidden()
				.accessibilityHidden(true)
				.onGeometryChange(for: CGFloat.self) { $0.size.width.rounded(.up) } action: { width = $0 }
			}
	}
}

/// An account and its balance. The balance always shows whole: the name gives
/// way first, down to a few letters. When even that won't fit beside the
/// balance the tile steps aside, and then the name. Every row keeps room for
/// the sidebar's widest balance, so they all make the same choice.
struct SidebarAccountRow: View {
	static let nameMinimum: CGFloat = 36

	let account: SidebarAccount
	let format: MoneyFormat
	let shown: AccountIdentityShown
	/// The account's card, drawn in place of its tile.
	var card: CardArt?
	let isCurrent: Bool
	@Environment(\.sidebarBalanceColumn) private var balanceColumn

	private var balance: String { format.amount(account.balance) }

	var body: some View {
		ViewThatFits(in: .horizontal) {
			line(showsName: true, showsTile: true)
			line(showsName: true, showsTile: false)
			line(showsName: false, showsTile: false)
		}
		.reportsFrame("sidebar.row.\(account.id)")
		.fontWeight(isCurrent ? .medium : .regular)
		.padding(.leading, 26)
		.modifier(CurrentRowFill(isCurrent: isCurrent))
		.help(account.name)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel("\(account.name), \(balance)")
		.accessibilityIdentifier("sidebar.account.\(account.id)")
	}

	@ViewBuilder private var tile: some View {
		if let card {
			CardMini(card)
		} else {
			AccountTile(shown: shown, size: 18, account: account.id, name: account.name)
		}
	}

	private func line(showsName: Bool, showsTile: Bool) -> some View {
		HStack(spacing: Spacing.s2) {
			if showsTile {
				tile
					.frame(width: Size.cardMini)
					.opacity(account.isInactive && !isCurrent ? 0.55 : 1)
			}
			if showsName {
				Text(account.name)
					.foregroundStyle(isCurrent ? Color.textPrimary : (account.isInactive ? Color.textTertiary : Color.textSecondary))
					.lineLimit(1)
					.truncationMode(.tail)
					.frame(minWidth: Self.nameMinimum, idealWidth: Self.nameMinimum, maxWidth: .infinity, alignment: .leading)
					.reportsFrame("sidebar.name.\(account.id)")
			} else {
				Spacer(minLength: 0)
			}
			Text(balance)
				.font(.figures(.body))
				.foregroundStyle(account.isInactive && !isCurrent ? Color.textTertiary : Color.textPrimary)
				.lineLimit(1)
				.fixedSize()
				.reportsFrame("sidebar.balance.\(account.id)")
				// Only the choice of line counts the widest balance; the name gets the room this one leaves.
				.frame(idealWidth: balanceColumn, alignment: .trailing)
				.layoutPriority(1)
		}
	}
}

private struct SettingsRow: View {
	let isCurrent: Bool
	let action: () -> Void

	var body: some View {
		Button(action: action) {
			Label(Screen.settings.title, systemImage: Screen.settings.symbol)
				.labelStyle(SidebarIconLabelStyle())
				.frame(maxWidth: .infinity, alignment: .leading)
				.padding(.horizontal, Spacing.s2)
				.frame(height: 30)
				.background(isCurrent ? AnyShapeStyle(.surfaceSelected) : AnyShapeStyle(.clear), in: .rect(cornerRadius: Radius.control))
				.contentShape(.rect)
		}
		.buttonStyle(.plain)
		.foregroundStyle(Color.textPrimary)
		.fontWeight(isCurrent ? .medium : .regular)
		.padding(.horizontal, Spacing.s2)
		.padding(.bottom, Spacing.s3)
		.accessibilityIdentifier("sidebar.settings")
		.accessibilityAddTraits(isCurrent ? .isSelected : [])
	}
}
