import VeritasCore
import VeritasDesign
import VeritasKit

enum RegisterDeletion {
	@MainActor @discardableResult
	static func delete(_ rows: [RegisterRow], from register: RegisterModel, in workspace: WorkspaceModel, toasts: ToastCenter?) -> Task<Void, Never> {
		let ids = rows.map(\.id)
		return Task {
			if let deleted = await register.delete(ids) { toasts?.offerUndo(deleted, in: workspace) }
		}
	}
}
