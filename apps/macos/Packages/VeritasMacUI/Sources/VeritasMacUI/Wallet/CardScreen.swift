import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// A gift card's or a tracked transit card's own page (design/layouts.md §22): the card and what's
/// on it, then its register. A balance that only goes down has nothing to say as a graph.
struct CardScreen: View {
	@Bindable var workspace: WorkspaceModel
	let accountID: String
	@State private var card: CardModel
	@State private var wallet: WalletModel
	@State private var register: RegisterModel
	@State private var accounts: AccountsModel
	@State private var editing: TransactionEditorModel?
	@State private var moving: MoveMoneyModel?
	@State private var deleting: [RegisterRow] = []
	@State private var deletingPayments: [RegisterRow] = []
	@State private var putAway: WalletCard?
	@State private var form: CardForm?
	@State private var search = ""
	@State private var lamp = CardLamp()
	@AppStorage(Celebrations.giftCardSpentKey, store: AppPreferences.store) private var postmarks = true
	@State private var stamped: Date?
	@Environment(\.effectStarted) private var effectStarted
	/// The used-up notice waits for the postmark to land.
	@State private var isNoticed = false
	@Environment(ToastCenter.self) private var toasts: ToastCenter?

	init(workspace: WorkspaceModel, accountID: String, register: RegisterModel? = nil) {
		self.workspace = workspace
		self.accountID = accountID
		_card = State(initialValue: CardModel(workspace: workspace, accountID: accountID))
		_wallet = State(initialValue: WalletModel(workspace: workspace))
		_register = State(initialValue: register ?? RegisterModel(workspace: workspace, scope: .account(accountId: accountID)))
		_accounts = State(initialValue: AccountsModel(workspace: workspace))
	}

	private var name: String { card.card?.name ?? workspace.title(of: .account(id: accountID)) }
	private var isEmpty: Bool { register.hasLoaded && register.total == 0 && register.filter == RegisterModel.unfiltered }

	var body: some View {
		VStack(alignment: .leading, spacing: 0) {
			NoticeStack(notices)
			VStack(alignment: .leading, spacing: Spacing.s3) {
				if let shown = card.card {
					CardHeader(model: card, art: CardArt(shown, in: workspace.cards), account: accounts.account(accountID), lamp: lamp, postmark: postmarks ? shown.postmark(landing: stamped) : nil, changeDesign: wallet.isReadOnly ? nil : { form = .design(shown) }, openEnvelope: workspace.openEnvelope)
				}
				SearchField(WalletWords.searchThisCard, text: $search, identifier: "card.search", isSearching: register.isSearching)
					.frame(maxWidth: 260)
					.controlSize(.large)
					.task(id: search) { await applySearch() }
			}
			.padding(.horizontal, Spacing.s5)
			.padding(.top, notices.isEmpty ? Spacing.s4 : Spacing.s2)
			.padding(.bottom, Spacing.s3)
			// A short window takes its height from the rows, never from the figure.
			.fixedSize(horizontal: false, vertical: true)
			RegisterTable(model: register, notes: notes, caption: { card.setAside($0) }) { open($0) } delete: { rows in
				Task {
					deletingPayments = await register.paymentsDeleted(with: rows)
					deleting = rows
				}
			}
			.overlay { tableState }
		}
		.loads(card.card == nil, failure: register.failure ?? wallet.failure, in: workspace) {
			await wallet.reload()
			await load()
		}
		.background(.surfaceWindow)
		.navigationTitle(name)
		.navigationSubtitle(card.subtitle ?? "")
		.toolbar { toolbar }
		.takeover(item: $editing, size: .medium) { TransactionSheet(model: $0) }
		.takeover(item: $moving, size: .medium) { MoveMoneySheet(model: $0) }
		.cardForms($form, in: wallet)
		.confirmsPuttingAway($putAway, in: wallet, updateBalance: { form = .money($0, .updateBalance) }) { putAway($0) }
		.confirmsDeletion(of: $deleting, payments: deletingPayments, in: register, workspace: workspace)
		.task(id: workspace.changeCount) { await load() }
		.onChange(of: isUsedUp, initial: true) { was, used in
			isNoticed = was && used
			guard used, !was else { return stamped = nil }
			if postmarks {
				stamped = .now
				effectStarted?(.cardSpent)
			}
			Task {
				if postmarks { try? await Task.sleep(for: .seconds(Postmark.length * Motion.timeScale)) }
				Motion.perform(.settle) { isNoticed = true }
			}
		}
		.onChange(of: workspace.cardRequest, initial: true) { _, request in
			guard case .money(let id, let action) = request, let shown = card.card, shown.id == id else { return }
			workspace.cardRequest = nil
			form = .money(shown, action)
		}
		.focusedSceneValue(\.cardMoney, CardMoneyActions(card.card, in: wallet) { form = .money($0, $1) })
		.onDisappear { if let id = card.card?.id { workspace.cardSecrets.hide(cardID: id) } }
		.containerIdentifier("screen.card")
		.accessibilityLabel(name)
	}

	private var isUsedUp: Bool { card.card.map { workspace.cards.justUsedUp.contains($0.id) } ?? false }
	private var noticeID: String { "card.\(accountID)" }

	private var notices: [NoticeItem] {
		var items: [NoticeItem] = []
		if let notice = card.notice, !workspace.dismissals.hides(noticeID, saying: notice.text) {
			items.append(NoticeItem(id: "card.notice", kind: notice.warns ? .warning : .info, message: notice.text) {
				Motion.perform(.leave) { workspace.dismissals.dismiss(noticeID, saying: notice.text, lasts: .untilItChanges) }
			})
		}
		if let shown = card.card, isUsedUp, isNoticed {
			items.append(NoticeItem(
				id: "card.usedUp", kind: .success, message: WalletFormWords.usedAll,
				action: wallet.isReadOnly ? nil : Notice.Action(WalletWords.putAway, identifier: "card.usedUp.putAway") { putAway = shown }
			) {
				Motion.perform(.leave) { workspace.cards.closeUsedUpNotice(shown.id) }
			})
		}
		return items
	}

	@ViewBuilder private var tableState: some View {
		if !register.hasLoaded {
			ScreenState(kind: .loading)
		} else if isEmpty {
			EmptyState(WalletWords.emptyRegisterTitle, message: WalletWords.emptyRegisterMessage(card.card?.kind ?? .gift)) { EmptyView() }
				.frame(maxWidth: .infinity, maxHeight: .infinity)
				.accessibilityIdentifier("card.empty")
		} else if register.matchesNothing {
			RegisterNoMatch(register: register, search: $search)
		}
	}

	private var notes: RegisterNotesContext {
		RegisterNotesContext(
			tags: workspace.tagDirectory,
			edit: { open($0) },
			setTagColor: { tag, color in Task { await workspace.setTagColor(tag, color) } },
			tagColor: { TagColorModel(workspace: workspace, tag: $0) },
			manageTags: { workspace.perform(.manageTags) },
			isReadOnly: register.isReadOnly
		)
	}

	@ToolbarContentBuilder private var toolbar: some ToolbarContent {
		if let shown = card.card {
			ToolbarItem(placement: .primaryAction) {
				MoreMenu(identifier: "card.more") {
					WalletCardMenu(card: shown, wallet: wallet, actions: actions, lamp: (lamp, CardArt(shown, in: workspace.cards)))
					if workspace.cardSecrets.isUnlocked {
						Divider()
						LockCardDetails(secrets: workspace.cardSecrets)
					}
				}
			}
			if shown.putAway != nil {
				ToolbarItem(placement: .primaryAction) {
					Button(WalletWords.bringBack) { actions.bringBack(shown) }
						.buttonStyle(.primary)
						.disabled(wallet.isReadOnly)
						.accessibilityIdentifier("card.bringBack.primary")
				}
				.sharedBackgroundVisibility(.hidden)
				.visibilityPriority(.high)
			} else {
				let isTransit = shown.kind == .transit
				ToolbarItem(placement: .primaryAction) {
					Button(isTransit ? WalletWords.updateBalance : WalletWords.addMoney) { actions.money(shown, isTransit ? .updateBalance : .load) }
						.disabled(wallet.isReadOnly)
						.accessibilityIdentifier(isTransit ? "card.updateBalance.toolbar" : "card.addMoney.toolbar")
				}
				ToolbarItem(placement: .primaryAction) {
					Button(isTransit ? WalletWords.reload : WalletWords.recordPurchase) { actions.money(shown, isTransit ? .load : .spend) }
						.buttonStyle(.primary)
						.disabled(wallet.isReadOnly)
						.accessibilityIdentifier(isTransit ? "card.reload.primary" : "card.recordPurchase.primary")
				}
				.sharedBackgroundVisibility(.hidden)
				.visibilityPriority(.high)
			}
		}
	}

	private var actions: WalletCardActions {
		WalletCardActions(
			money: { form = .money($0, $1) },
			changeDesign: { form = .design($0) },
			edit: { form = .edit($0) },
			copy: { card, field in Task { await workspace.copyCardDetail(field, of: card.id, toasts: toasts, fromMenu: true) } },
			putAway: { putAway = $0 },
			bringBack: { card in Task { if await wallet.bringBack(card) { toasts?.offerUndo(WalletWords.broughtBack(card.name), in: workspace) } } }
		)
	}

	private func putAway(_ card: WalletCard) {
		workspace.go(to: .screen(.wallet))
		Task {
			if await wallet.putAway(card) { toasts?.offerUndo(WalletWords.didPutAway(card.name, deletes: card.isDeletedWhenPutAway), in: workspace) }
		}
	}

	private func open(_ row: RegisterRow) {
		if row.transferAccountId != nil, row.lines.isEmpty {
			moving = MoveMoneyModel(workspace: workspace, fromID: accountID, editing: row)
		} else {
			editing = TransactionEditorModel(workspace: workspace, accountID: accountID, editing: row)
		}
	}

	private func applySearch() async {
		if !search.isEmpty { try? await Task.sleep(for: .milliseconds(200)) }
		guard !Task.isCancelled else { return }
		let typed = search.trimmingCharacters(in: .whitespaces)
		let query = typed.isEmpty ? nil : typed
		guard register.filter.search != query else { return }
		await register.setFilter { $0.search = query }
	}

	/// The envelopes' names first, so a row's caption is whole when the row arrives.
	private func load() async {
		await card.load()
		await register.load()
		await accounts.load()
	}
}

extension View {
	/// A card that still holds money, or is short, is sent to Update Balance first (GC-7.2).
	func confirmsPuttingAway(_ card: Binding<WalletCard?>, in wallet: WalletModel, updateBalance: @escaping (WalletCard) -> Void, confirm: @escaping (WalletCard) -> Void) -> some View {
		takeoverConfirm(
			item: card,
			title: { WalletWords.putAwayTitle($0.name, deletes: $0.isDeletedWhenPutAway) },
			message: { card in
				if case .holdsMoney(let why) = wallet.puttingAway(card) { why } else { WalletWords.putAwayMessage(deletes: card.isDeletedWhenPutAway) }
			},
			option: { card in wallet.erasedWhenPutAway(card).map { ConfirmOption($0, isOn: Binding { wallet.erasesDetails } set: { wallet.erasesDetails = $0 }, identifier: "card.putAway.erase") } }
		) { card in
			let isReady = wallet.puttingAway(card) == .ready
			ConfirmButton(!isReady ? WalletWords.updateBalance : card.isDeletedWhenPutAway ? WalletWords.delete : WalletWords.putAwayConfirm) {
				if isReady { confirm(card) } else { updateBalance(card) }
			}
			.accessibilityIdentifier(isReady ? "card.putAway.confirm" : "card.putAway.updateBalance")
		}
		.onChange(of: card.wrappedValue?.id) { _, opened in
			if opened != nil { wallet.erasesDetails = false }
		}
	}

	/// Only a card with a number or a PIN is asked about, because removing it erases them.
	func confirmsRemoving(_ card: Binding<WalletCard?>, secrets: CardSecrets, confirm: @escaping (WalletCard) -> Void) -> some View {
		takeoverConfirm(
			item: card,
			title: { WalletWords.removeTitle($0.name) },
			message: { WalletWords.removeMessage(number: secrets.has(.number, on: $0.id), pin: secrets.has(.pin, on: $0.id)) }
		) { card in
			ConfirmButton(WalletWords.removeConfirm, role: .destructive) { confirm(card) }
				.accessibilityIdentifier("card.remove.confirm")
		}
	}
}

extension WalletCard {
	/// A gift card with nothing left on it, whether or not it's put away yet.
	func postmark(landing start: Date? = nil) -> CardPostmark? {
		guard kind == .gift, offerPutAway || putAway.map({ !$0.withMoney }) == true else { return nil }
		return CardPostmark(WalletWords.postmark, start: start)
	}
}

/// Shown only while there's something to lock.
struct LockCardDetails: View {
	let secrets: CardSecrets

	var body: some View {
		if secrets.isUnlocked {
			Button(WalletWords.lockDetails) { Task { await secrets.lock() } }
				.accessibilityIdentifier("card.lockDetails")
		}
	}
}

/// The card beside what's on it. In a narrow window the rows go under the figure.
struct CardHeader: View {
	/// A 19-digit number stays on one line.
	static let privateRowsWidth: CGFloat = 360
	private static let rowsWidth: CGFloat = 300
	/// What the card and the figure need beside the rows.
	private static let besideRows: CGFloat = 600

	let model: CardModel
	let art: CardArt
	let account: AccountDetail?
	let lamp: CardLamp
	let postmark: CardPostmark?
	let changeDesign: (() -> Void)?
	let openEnvelope: (String) -> Void
	@State private var width: CGFloat = 0
	@Environment(\.cardFlight) private var flight

	private var rowsWidth: CGFloat { details.isEmpty ? Self.rowsWidth : Self.privateRowsWidth }
	private var isNarrow: Bool { width < Self.besideRows + rowsWidth }
	private var secrets: CardSecrets { model.workspace.cardSecrets }
	private var details: [(field: CardDetailField, title: String)] {
		guard let card = model.card else { return [] }
		return [(.number, WalletWords.number), (.pin, WalletWords.pin)].filter { secrets.has($0.0, on: card.id) }
	}
	private var hasRows: Bool { model.expiry != nil || !details.isEmpty }

	var body: some View {
		HStack(alignment: .top, spacing: Spacing.s5) {
			LampCard(art: art, isPutAway: model.card?.putAway != nil, postmark: postmark, lamp: lamp, changeDesign: changeDesign)
				.frame(width: isNarrow ? Size.cardHeaderNarrow : Size.cardHeader)
				.opacity(model.card.map { flight?.isAway($0.id) == true } == true ? 0 : 1)
				.reportsCardFrame(when: width > 0) { frame in
					guard let card = model.card, let account = card.account else { return }
					flight?.header(card.id, account: account.id, at: frame)
				}
			VStack(alignment: .leading, spacing: Spacing.s3) {
				figure
				if isNarrow, hasRows { rows }
				Details(.card, identifier: "card.details") {
					HStack(spacing: Spacing.s5) {
						LabeledFigure(title: WalletWords.cleared, value: amount(account?.cleared))
						LabeledFigure(title: WalletWords.uncleared, value: amount(account?.uncleared))
					}
					if model.followsPurchases {
						LabeledFigure(title: WalletWords.budgetFollows, value: WalletWords.on)
							.accessibilityIdentifier("card.follows")
					}
				}
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			if !isNarrow, hasRows {
				rows
					.frame(width: rowsWidth)
					.padding(.top, -Spacing.s2)
			}
		}
		.padding(Spacing.s4)
		.frame(maxWidth: .infinity, alignment: .leading)
		.cardSurface()
		.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
		.containerIdentifier("card.header")
	}

	private func amount(_ value: Int64?) -> String { value.map(model.format.amount) ?? " " }

	@ViewBuilder private var figure: some View {
		VStack(alignment: .leading, spacing: Spacing.s1) {
			if let figure = model.figure {
				VStack(alignment: .leading, spacing: 0) {
					Text(figure.label)
						.font(.text(.body))
						.foregroundStyle(.textSecondary)
					Text(figure.text)
						.font(.figures(.display, weight: .semibold))
						.foregroundStyle(.textPrimary)
						.lineLimit(1)
						.minimumScaleFactor(0.5)
						.valueChange(figure.text)
				}
				.accessibilityElement(children: .combine)
				.accessibilityIdentifier("card.figure")
			}
			if let line = model.envelopeLine {
				HStack(spacing: 0) {
					Text(line.before).foregroundStyle(.textSecondary)
					if let envelope = line.envelope {
						Button(envelope.name) { openEnvelope(envelope.id) }
							.buttonStyle(.accentLink)
							.accessibilityIdentifier("card.envelope")
					}
				}
				.font(.text(.body))
				.lineLimit(line.envelope == nil ? 2 : 1)
				.accessibilityElement(children: .contain)
			}
		}
	}

	private var rows: some View {
		VStack(spacing: 0) {
			if let card = model.card {
				ForEach(details, id: \.field) { PrivateRow(title: $0.title, field: $0.field, cardID: card.id, workspace: model.workspace) }
			}
			if let expiry = model.expiry { row(WalletWords.expires, expiry, warns: model.expiryWarns, id: "card.expires") }
		}
	}

	private func row(_ title: String, _ value: String, warns: Bool, id: String) -> some View {
		HStack(spacing: Spacing.s3) {
			Text(title).foregroundStyle(.textSecondary)
			Spacer(minLength: Spacing.s3)
			CardFact(value: value, warns: warns)
		}
		.font(.text(.body))
		.frame(height: Size.controlXL - Spacing.s3)
		.accessibilityElement(children: .combine)
		.accessibilityIdentifier(id)
	}
}
