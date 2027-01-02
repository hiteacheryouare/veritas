import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// A form open over a page that shows cards.
enum CardForm: Identifiable {
	case add(CardKind)
	case edit(WalletCard)
	case design(WalletCard)
	case money(WalletCard, CardMoneyModel.Action)
	case details(WalletCard)

	var id: String {
		switch self {
		case .add(let kind): "add.\(kind)"
		case .edit(let card): "edit.\(card.id)"
		case .design(let card): "design.\(card.id)"
		case .money(let card, let action): "\(action).\(card.id)"
		case .details(let card): "details.\(card.id)"
		}
	}

	var size: TakeoverSize {
		switch self {
		case .design: .large
		case .add, .edit, .money(_, .spend): .medium
		case .money, .details: .small
		}
	}
}

extension View {
	func cardForms(_ form: Binding<CardForm?>, in wallet: WalletModel) -> some View {
		modifier(CardForms(form: form, wallet: wallet))
	}
}

private struct CardForms: ViewModifier {
	@Binding var form: CardForm?
	let wallet: WalletModel
	@Environment(ToastCenter.self) private var toasts: ToastCenter?

	func body(content: Content) -> some View {
		content.takeover(item: $form, size: form?.size ?? .medium) { shown in
			switch shown {
			case .add(let kind): CardFormSheet(workspace: wallet.workspace, kind: kind)
			case .edit(let card): CardFormSheet(workspace: wallet.workspace, purpose: .edit(card))
			case .design(let card):
				CardDesignPicker(kind: card.kind, words: wallet.words(card).strip, look: wallet.look(of: card)) { look in
					Task { if await wallet.changeDesign(of: card, to: look) { toasts?.offerUndo(WalletFormWords.saved(card.name), icon: .done, in: wallet.workspace) } }
				}
			case .money(let card, let action):
				CardMoneySheet(model: CardMoneyModel(workspace: wallet.workspace, card: card, action: action)) { form = .money(card, .load) }
			case .details(let card):
				CardDetailsSheet(
					model: CardDetailsModel(workspace: wallet.workspace, card: card),
					actions: CardDetailsSheet.Actions(edit: { form = .edit($0) }, changeDesign: { form = .design($0) }, reload: { form = .money($0, .load) })
				)
			}
		}
	}
}
