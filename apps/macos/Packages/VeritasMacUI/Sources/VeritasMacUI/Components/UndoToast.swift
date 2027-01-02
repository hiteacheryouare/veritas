import SwiftUI
import VeritasDesign
import VeritasKit

extension ToastCenter {
	/// Undo takes back the change `model` recorded as `step`, or the one it just recorded, and nothing later.
	/// A step that also brought a card back, or took one off the Wallet, says that instead.
	func offerUndo(_ message: String, in model: WorkspaceModel, step: Int? = nil, spoken: String? = nil) {
		let step = step ?? model.stepCount
		guard step == model.stepCount, !isHeld(for: step) else { return }
		let news = model.cardNews.flatMap { $0.step == step ? $0.message : nil }
		let message = news ?? message
		if news != nil, current?.tag == step, current?.message == message { return }
		offer(message, step: step, spoken: news == nil ? spoken : nil, in: model)
	}

	func offerUndo(_ deleted: Deleted, in model: WorkspaceModel) {
		guard deleted.saysMore else { return offerUndo(deleted.message, in: model) }
		offer(model.message(for: deleted), step: model.stepCount, holdsPlace: true, in: model)
	}

	private func offer(_ message: String, step: Int, spoken: String? = nil, holdsPlace: Bool = false, in model: WorkspaceModel) {
		show(message, tag: step, spoken: spoken, holdsPlace: holdsPlace) { [weak model] in
			guard let model, model.stepCount == step else { return }
			await model.undo()
		}
	}
}
