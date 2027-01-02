import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

extension ToastCenter {
	/// Undo takes back the change `model` recorded as `step`, or the one it just recorded, and nothing later.
	/// A step that also brought a card back, or took one off the Wallet, says that instead.
	func offerUndo(_ message: String, icon: ToastIcon, in model: WorkspaceModel, step: Int? = nil, spoken: String? = nil) {
		let step = step ?? model.stepCount
		guard step == model.stepCount, !isHeld(for: step) else { return }
		let news = model.cardNews.flatMap { $0.step == step ? $0 : nil }
		let message = news?.message ?? message
		if news != nil, current?.tag == step, current?.message == message { return }
		offer(message, icon: news?.icon ?? icon, step: step, spoken: news == nil ? spoken : nil, in: model)
	}

	func offerUndo(_ deleted: Deleted, in model: WorkspaceModel) {
		guard deleted.saysMore else { return offerUndo(deleted.message, icon: .deleted, in: model) }
		offer(model.message(for: deleted), icon: .deleted, step: model.stepCount, holdsPlace: true, in: model)
	}

	func offerUndo(puttingAway card: WalletCard, in model: WorkspaceModel) {
		offerUndo(WalletWords.didPutAway(card.name, deletes: card.isDeletedWhenPutAway), icon: card.isDeletedWhenPutAway ? .deleted : .archived, in: model)
	}

	private func offer(_ message: String, icon: ToastIcon, step: Int, spoken: String? = nil, holdsPlace: Bool = false, in model: WorkspaceModel) {
		show(message, icon: icon, tag: step, spoken: spoken, holdsPlace: holdsPlace) { [weak model] in
			guard let model, model.stepCount == step else { return }
			await model.undo()
		}
	}
}

extension CardNews {
	var icon: ToastIcon {
		switch kind {
		case .broughtBack: .added
		case .leftTheWallet: .removed
		}
	}
}

extension InterestNews {
	var icon: ToastIcon {
		switch effect {
		case .added: .added
		case .changed: .changed
		case .movedUnpaid: .moved
		}
	}
}

extension ToastIcon {
	/// For an approved suggestion, as `ProposalWords.approved` words it.
	static func approved(_ op: String) -> ToastIcon {
		switch op {
		case "budget.set", "goal.update", "transaction.categorize": .changed
		case "budget.move": .budgetMoved
		case "goal.create", "rule.create": .added
		default: .done
		}
	}
}
