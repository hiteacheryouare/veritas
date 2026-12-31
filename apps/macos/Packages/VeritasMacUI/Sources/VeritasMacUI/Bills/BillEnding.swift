import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

extension BillsModel {
	func endOfferingUndo(_ billId: String, toasts: ToastCenter?) async {
		let name = bill(billId)?.nameInSentence
		var step: Int?
		guard await end(billId, saved: { step = $0 }) else { return }
		toasts?.offerUndo(BillWords.ended(name ?? BillWords.unnamedInSentence(.bill)), in: workspace, step: step)
	}

	func postOfferingUndo(_ card: BillCard, datedToday: Bool, toasts: ToastCenter?) async {
		var step: Int?
		guard await post(card, datedToday: datedToday, saved: { step = $0 }) else { return }
		toasts?.offerUndo(BillWords.posted(card.nameInSentence), in: workspace, step: step)
	}

	func payOfferingUndo(_ pay: BillPayModel, having read: LinesToRead, usingNewInterest: Bool = false, toasts: ToastCenter?) async -> Bool {
		var step: Int?
		let name = pay.card.nameInSentence
		let saved = usingNewInterest ? await pay.saveUsingNewInterest(having: read, saved: { step = $0 }) : await pay.save(having: read, saved: { step = $0 })
		guard saved else { return false }
		let words = pay.fundingShort.isEmpty ? BillWords.markedPaid(name, isIncome: pay.card.receives) : BillWords.markedPaid(name, short: pay.fundingShort, format: format)
		toasts?.offerUndo(words, in: workspace, step: step, spoken: read.press?.awaited.map { "\(words). \($0)" })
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
						var step: Int?
						if await model.delete(doomed.id, saved: { step = $0 }) { toasts?.offerUndo(BillWords.deleted(doomed.name), in: model.workspace, step: step) }
					}
				}
				.accessibilityIdentifier("bill.\(doomed.id).confirmDelete")
			}
	}
}
