import VeritasDesign
import VeritasKit

extension BillsModel {
	func endOfferingUndo(_ billId: String, toasts: ToastCenter?) async {
		let name = bill(billId).flatMap { [$0.displayName, $0.name, $0.payeeName].compactMap(\.self).first { !$0.isEmpty } }
		guard await end(billId) else { return }
		toasts?.offerUndo(name.map { "Ended \($0)" } ?? "Ended the bill", in: workspace)
	}
}
