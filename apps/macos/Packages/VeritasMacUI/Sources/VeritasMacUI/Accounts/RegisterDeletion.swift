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
			Button(rows.count == 1 ? "Delete Transaction" : "Delete \(rows.count) Transactions", role: .destructive) {
				Self.delete($rows, from: register, in: workspace, toasts: toasts)
			}
		}
	}

	/// Clearing `rows` closes the confirm here, not in the button's style: an
	/// accessibility press, as VoiceOver makes, runs this action and skips the style.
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

	/// What else goes, and that Undo brings it back. A transfer, or a split's transfer
	/// line, takes its other side with it, unless that side is being deleted too.
	static func consequence(of rows: [RegisterRow], payments: [String]) -> String {
		let ids = Set(rows.map(\.id))
		let transferRows = rows.filter { $0.isTransfer && !ids.contains($0.counterpartId ?? "") }.count
		let transferLines = rows.flatMap(\.lines).filter { $0.transferAccountId != nil && !ids.contains($0.counterpartId ?? "") }.count
		let transfers = transferRows + transferLines
		let accounts = Set(rows.map(\.accountId)).count
		return switch (payments.count, transfers) {
		case (1, _): "The whole payment goes too, and Undo brings it all back. \(payments[0])."
		case (2..., _): "The \(payments.count) payments these rows belong to go too, and Undo brings them all back. \(payments.joined(separator: ". "))."
		case (_, 1): "The matching row in the other account goes too, and Undo brings \(rows.count == 1 ? "both" : "them all") back."
		case (_, 2...): "The matching rows in the other accounts go too, and Undo brings them all back."
		default:
			if rows.count == 1, let row = rows.first {
				"This removes the transaction from \(row.accountName), and Undo brings it back."
			} else if accounts == 1, let row = rows.first {
				"This removes \(rows.count) transactions from \(row.accountName), and Undo brings them back."
			} else {
				"This removes \(rows.count) transactions from \(accounts) accounts, and Undo brings them back."
			}
		}
	}
}
