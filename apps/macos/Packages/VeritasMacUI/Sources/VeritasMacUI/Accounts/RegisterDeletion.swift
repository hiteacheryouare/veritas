import SwiftUI
import VeritasCore
import VeritasKit

extension View {
	/// The confirmation before rows leave a register. A transfer's other side
	/// goes too, and so does the whole payment a loan's side belongs to.
	func confirmsDeletion(of rows: Binding<[RegisterRow]>, payments: [RegisterRow], in register: RegisterModel) -> some View {
		confirmationDialog(
			rows.wrappedValue.count == 1 ? "Delete this transaction?" : "Delete \(rows.wrappedValue.count) transactions?",
			isPresented: Binding(get: { !rows.wrappedValue.isEmpty }, set: { if !$0 { rows.wrappedValue = [] } })
		) {
			Button("Delete", role: .destructive) {
				let ids = rows.wrappedValue.map(\.id)
				Task { await register.delete(ids) }
			}
		} message: {
			if !payments.isEmpty {
				Text("The whole payment goes too. \(payments.map(register.describe).joined(separator: ". ")).")
			} else if rows.wrappedValue.contains(where: \.isTransfer) {
				Text("A transfer's other side goes too.")
			}
		}
	}
}
