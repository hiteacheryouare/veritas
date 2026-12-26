import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

extension BillsModel {
	func endOfferingUndo(_ billId: String, toasts: ToastCenter?) async {
		let name = bill(billId)?.nameInSentence
		guard await end(billId) else { return }
		toasts?.offerUndo(BillWords.ended(name ?? BillWords.unnamedInSentence(.bill)), in: workspace, step: savedStep)
	}

	func postOfferingUndo(_ card: BillCard, datedToday: Bool, toasts: ToastCenter?) async {
		guard await post(card, datedToday: datedToday) else { return }
		toasts?.offerUndo(BillWords.posted(card.nameInSentence), in: workspace, step: savedStep)
	}

	func payOfferingUndo(_ card: BillCard, magnitude: Int64, date: String, toasts: ToastCenter?) async -> Bool {
		guard await pay(card, magnitude: magnitude, date: date) else { return false }
		toasts?.offerUndo(BillWords.markedPaid(card.nameInSentence, isIncome: card.receives), in: workspace, step: savedStep)
		return true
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
					BillEditor(model: model, editing: editing, toasts: toasts)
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
			.takeoverConfirm(item: $model.deleting, title: { BillWords.confirmDelete($0.name) }, message: { _ in BillWords.deleteMessage }) { doomed in
				ConfirmButton(BillWords.delete(doomed.filing), role: .destructive) {
					Task {
						if await model.delete(doomed.id) { toasts?.offerUndo(BillWords.deleted(doomed.name), in: model.workspace, step: model.savedStep) }
					}
				}
				.accessibilityIdentifier("bill.\(doomed.id).confirmDelete")
			}
	}
}
