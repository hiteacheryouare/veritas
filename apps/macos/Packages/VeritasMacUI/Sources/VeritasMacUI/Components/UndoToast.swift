import SwiftUI
import VeritasDesign
import VeritasKit

extension ToastCenter {
	/// Call right after `model` records the change; Undo takes back that change and nothing later.
	func offerUndo(_ message: String, in model: WorkspaceModel) {
		let step = model.stepCount
		show(message, tag: step) { [weak model] in
			guard let model, model.stepCount == step else { return }
			await model.undo()
		}
	}
}
