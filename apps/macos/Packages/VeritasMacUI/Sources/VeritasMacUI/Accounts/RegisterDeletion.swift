import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

extension View {
	/// The confirmation before rows leave a register. A transfer's other side
	/// goes too, and so does the whole payment a loan's side belongs to.
	func confirmsDeletion(of rows: Binding<[RegisterRow]>, payments: [RegisterRow], in register: RegisterModel, workspace: WorkspaceModel) -> some View {
		modifier(RegisterDeletion(rows: rows, payments: payments, register: register, workspace: workspace))
	}
}

private struct RegisterDeletion: ViewModifier {
	@Binding var rows: [RegisterRow]
	let payments: [RegisterRow]
	let register: RegisterModel
	let workspace: WorkspaceModel
	@Environment(ToastCenter.self) private var toasts: ToastCenter?

	func body(content: Content) -> some View {
		content.takeoverConfirm(
			rows.count == 1 ? "Delete this transaction?" : "Delete \(rows.count) transactions?",
			isPresented: Binding(get: { !rows.isEmpty }, set: { if !$0 { rows = [] } }),
			message: message
		) {
			Button(rows.count == 1 ? "Delete Transaction" : "Delete \(rows.count) Transactions", role: .destructive) {
				let ids = rows.map(\.id)
				Task {
					if await register.delete(ids) {
						toasts?.offerUndo(ids.count == 1 ? "Deleted the transaction" : "Deleted \(ids.count) transactions", in: workspace)
					}
				}
			}
		}
	}

	private var message: String? {
		if !payments.isEmpty {
			"The whole payment goes too. \(payments.map(register.describe).joined(separator: ". "))."
		} else if rows.contains(where: \.isTransfer) {
			"The other account's side of this money move goes too."
		} else {
			nil
		}
	}
}
