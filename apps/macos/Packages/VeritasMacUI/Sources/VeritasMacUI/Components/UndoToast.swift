import SwiftUI
import VeritasDesign
import VeritasKit

extension ToastCenter {
	/// Undo takes back the change `model` recorded as `step`, or the one it just recorded, and nothing later.
	func offerUndo(_ message: String, in model: WorkspaceModel, step: Int? = nil) {
		let step = step ?? model.stepCount
		guard step == model.stepCount else { return }
		show(message, tag: step) { [weak model] in
			guard let model, model.stepCount == step else { return }
			await model.undo()
		}
	}
}
