import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

extension BillsModel {
	/// End, with the toast that takes it back.
	func endOfferingUndo(_ billId: String, toasts: ToastCenter?) async {
		let name = bill(billId)?.nameInSentence
		guard await end(billId) else { return }
		toasts?.offerUndo(BillWords.ended(name ?? BillWords.unnamedInSentence(.bill)), in: workspace)
	}
}

/// The dialogs both pages open: the editor, the icon picker and Delete….
struct BillDialogs: ViewModifier {
	@Bindable var model: BillsModel
	@Environment(ToastCenter.self) private var toasts: ToastCenter?

	func body(content: Content) -> some View {
		content
			.takeover(isPresented: Binding(get: { model.editing != nil }, set: { if !$0 { model.cancelEditing() } }), size: .medium) {
				if let editing = model.editing {
					BillEditor(model: model, editing: editing)
				}
			}
			.takeover(isPresented: Binding(get: { model.pickingIcon != nil }, set: { if !$0 { model.pickingIcon = nil } }), size: .medium) {
				if let id = model.pickingIcon, let bill = model.bill(id) {
					IconPicker(name: bill.shownName, icon: model.icon(id, stored: bill.icon)) { choice in
						var problem: String?
						let saved = await model.setIcon(id, choice) { problem = $0 }
						return saved ? nil : problem ?? ""
					}
				}
			}
			.takeoverConfirm(item: $model.deleting, title: { BillWords.confirmDelete(model.bill($0)?.nameInSentence ?? BillWords.unnamedInSentence(.bill)) }, message: { _ in BillWords.deleteMessage }) { id in
				ConfirmButton(BillWords.delete(model.bill(id)?.filing ?? .bill), role: .destructive) {
					let name = model.bill(id)?.nameInSentence ?? BillWords.unnamedInSentence(.bill)
					Task {
						if await model.delete(id) { toasts?.offerUndo(BillWords.deleted(name), in: model.workspace) }
					}
				}
				.accessibilityIdentifier("bill.\(id).confirmDelete")
			}
	}
}
