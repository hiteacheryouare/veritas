import VeritasCore
import VeritasDesign
import VeritasKit

enum RegisterDeletion {
	@MainActor @discardableResult
	static func delete(_ rows: [RegisterRow], from register: RegisterModel, in workspace: WorkspaceModel, toasts: ToastCenter?) -> Task<Void, Never> {
		let ids = rows.map(\.id)
		return Task {
			if await register.delete(ids) {
				toasts?.offerUndo(ids.count == 1 ? "Deleted the transaction" : "Deleted \(ids.count) transactions", in: workspace)
			}
		}
	}
}
