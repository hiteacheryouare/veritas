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

struct RegisterDeletion: ViewModifier {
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
			ConfirmButton(rows.count == 1 ? "Delete Transaction" : "Delete \(rows.count) Transactions", role: .destructive) {
				Self.delete($rows, from: register, in: workspace, toasts: toasts)
			}
			.accessibilityIdentifier("register.delete.confirm")
		}
	}

	static func delete(_ rows: Binding<[RegisterRow]>, from register: RegisterModel, in workspace: WorkspaceModel, toasts: ToastCenter?) {
		let ids = rows.wrappedValue.map(\.id)
		rows.wrappedValue = []
		Task {
			if await register.delete(ids) {
				toasts?.offerUndo(ids.count == 1 ? "Deleted the transaction" : "Deleted \(ids.count) transactions", in: workspace)
			}
		}
	}

	private var message: String {
		Self.consequence(of: rows, payments: payments.map(register.describe))
	}

	/// What else goes. A transfer, or a split's transfer
	/// line, takes its other side with it, unless that side is being deleted too.
	static func consequence(of rows: [RegisterRow], payments: [String]) -> String {
		let ids = Set(rows.map(\.id))
		let transferRows = rows.filter { $0.isTransfer && !ids.contains($0.counterpartId ?? "") }.count
		let transferLines = rows.flatMap(\.lines).filter { $0.transferAccountId != nil && !ids.contains($0.counterpartId ?? "") }.count
		let transfers = transferRows + transferLines
		let accounts = Set(rows.map(\.accountId)).count
		return switch (payments.count, transfers) {
		case (1, _): "This also deletes the whole payment. \(payments[0])."
		case (2..., _): "This also deletes \(payments.count) payments from these transactions: \(payments.joined(separator: ". "))."
		case (_, 1): "This also deletes the matching transaction in the other account."
		case (_, 2...): "This also deletes the matching transactions in the other accounts."
		default:
			if rows.count == 1, let row = rows.first {
				"This removes the transaction from \(row.accountName)."
			} else if accounts == 1, let row = rows.first {
				"This removes \(rows.count) transactions from \(row.accountName)."
			} else {
				"This removes \(rows.count) transactions from \(accounts) accounts."
			}
		}
	}
}
