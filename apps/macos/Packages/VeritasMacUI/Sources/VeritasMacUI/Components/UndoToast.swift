import SwiftUI
import VeritasDesign
import VeritasKit

extension ToastCenter {
	/// Undo takes back the change `model` recorded as `step`, or the one it just recorded, and nothing later.
	/// A step that also brought a card back, or took one off the Wallet, says that instead.
	func offerUndo(_ message: String, in model: WorkspaceModel, step: Int? = nil, spoken: String? = nil) {
		let step = step ?? model.stepCount
		guard step == model.stepCount else { return }
		let news = model.cardNews.flatMap { $0.step == step ? $0.message : nil }
		let message = news ?? message
		if news != nil, current?.tag == step, current?.message == message { return }
		show(message, tag: step, spoken: news == nil ? spoken : nil) { [weak model] in
			guard let model, model.stepCount == step else { return }
			await model.undo()
		}
	}
}
