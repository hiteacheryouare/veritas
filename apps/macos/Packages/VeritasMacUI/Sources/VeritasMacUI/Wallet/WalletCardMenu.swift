import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// What a card's menus can ask its page to do.
struct WalletCardActions {
	var money: (WalletCard, CardMoneyModel.Action) -> Void = { _, _ in }
	var addTransaction: (WalletCard) -> Void = { _ in }
	var moveMoney: (WalletCard) -> Void = { _ in }
	var changeDesign: (WalletCard) -> Void = { _ in }
	var edit: (WalletCard) -> Void = { _ in }
	var copy: (WalletCard, CardDetailField) -> Void = { _, _ in }
	var putAway: (WalletCard) -> Void = { _ in }
	var bringBack: (WalletCard) -> Void = { _ in }
	var remove: (WalletCard) -> Void = { _ in }
}

/// The open or picked card's money dialogs, published for the window so the Transactions menu reaches them.
@MainActor
struct CardMoneyActions {
	let kind: CardKind
	let available: Set<CardMoneyModel.Action>
	let open: (CardMoneyModel.Action) -> Void

	init?(_ card: WalletCard?, in wallet: WalletModel, open: @escaping (WalletCard, CardMoneyModel.Action) -> Void) {
		guard let card, !wallet.isReadOnly else { return nil }
		kind = card.kind
		available = card.moneyActions
		self.open = { open(card, $0) }
	}
}

extension FocusedValues {
	@Entry var cardMoney: CardMoneyActions?
}

/// A card's ⋯ and right-click menu, which are the same (design/layouts.md §22, Working with a card).
struct WalletCardMenu: View {
	let card: WalletCard
	let wallet: WalletModel
	let actions: WalletCardActions
	/// Only on the card's own page, where the lamp works.
	var lamp: (lamp: CardLamp, art: CardArt)?

	var body: some View {
		if card.putAway != nil {
			Button(WalletWords.bringBack) { actions.bringBack(card) }
				.disabled(wallet.isReadOnly)
				.accessibilityIdentifier("card.bringBack")
			copyItems
			lampButton
			editButton
		} else {
			switch card.kind {
			case .gift:
				money(WalletWords.recordPurchase, .spend, "card.recordPurchase")
				money(WalletWords.addMoney, .load, "card.addMoney")
				money(WalletWords.updateBalance, .updateBalance, "card.updateBalance")
			case .transit:
				money(WalletWords.reload, .load, "card.reload")
				if card.account != nil {
					money(WalletFormWords.recordRide, .spend, "card.recordRide")
					money(WalletWords.updateBalance, .updateBalance, "card.updateBalance")
				}
			case .credit, .debit:
				Button("Add Transaction…") { actions.addTransaction(card) }
					.disabled(wallet.isReadOnly)
					.accessibilityIdentifier("card.addTransaction")
				Button("Move Money…") { actions.moveMoney(card) }
					.disabled(wallet.isReadOnly)
					.accessibilityIdentifier("card.moveMoney")
			}
			Divider()
			if hasDetails {
				copyItems
				Divider()
			}
			Button(WalletWords.changeDesign) { actions.changeDesign(card) }
				.disabled(wallet.isReadOnly)
				.accessibilityIdentifier("card.changeDesign")
			lampButton
			editButton
			Divider()
			Button(WalletWords.moveLeft) { Task { await wallet.move(card, by: -1) } }
				.disabled(!wallet.canMove(card, by: -1))
				.accessibilityIdentifier("card.moveLeft")
			Button(WalletWords.moveRight) { Task { await wallet.move(card, by: 1) } }
				.disabled(!wallet.canMove(card, by: 1))
				.accessibilityIdentifier("card.moveRight")
			ending
		}
	}

	private func money(_ title: String, _ action: CardMoneyModel.Action, _ identifier: String) -> some View {
		Button(title) { actions.money(card, action) }
			.disabled(wallet.isReadOnly)
			.accessibilityIdentifier(identifier)
	}

	@ViewBuilder private var lampButton: some View {
		if let lamp, lamp.art.hasOtherForm { LampButton(lamp: lamp.lamp, art: lamp.art) }
	}

	private var secrets: CardSecrets { wallet.workspace.cardSecrets }
	private var hasDetails: Bool { secrets.has(.number, on: card.id) || secrets.has(.pin, on: card.id) }

	@ViewBuilder private var copyItems: some View {
		if secrets.has(.number, on: card.id) {
			Button(WalletFormWords.copyNumber) { actions.copy(card, .number) }
				.accessibilityIdentifier("card.copyNumber")
		}
		if secrets.has(.pin, on: card.id) {
			Button(WalletFormWords.copyPIN) { actions.copy(card, .pin) }
				.accessibilityIdentifier("card.copyPIN")
		}
	}

	private var editButton: some View {
		Button(WalletWords.editCard) { actions.edit(card) }
			.disabled(wallet.isReadOnly)
			.accessibilityIdentifier("card.edit")
	}

	@ViewBuilder private var ending: some View {
		if card.kind == .gift || (card.kind == .transit && card.account != nil) {
			Divider()
			Button(card.isDeletedWhenPutAway ? WalletWords.deleteCard : WalletWords.putAway) { actions.putAway(card) }
				.disabled(wallet.isReadOnly)
				.accessibilityIdentifier("card.putAway")
		} else if card.canRemove {
			Divider()
			Button(WalletWords.removeCard) { actions.remove(card) }
				.disabled(wallet.isReadOnly)
				.accessibilityIdentifier("card.remove")
		}
	}
}
