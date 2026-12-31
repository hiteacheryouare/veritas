import Foundation
import VeritasCore
import VeritasKit

/// An import by someone who goes straight through: read, saved where the panel says, and opened.
extension WorkspaceModel {
	func importActualZip(_ zip: URL, skippingUpgrade: Bool = true) async {
		await startImport(ofActualZip: zip)
		await saveImport(skippingUpgrade: skippingUpgrade)
	}

	func createYnabBudget(name: String, request: YnabRequest, skippingUpgrade: Bool = true) async {
		await startImport(ofYnab: request, named: name)
		await saveImport(skippingUpgrade: skippingUpgrade)
	}

	private func saveImport(skippingUpgrade: Bool = true) async {
		guard let flow = onboarding, flow.entry == .importing else { return }
		await flow.advance()
		if flow.step == .backups { await flow.skipBackupFolder() }
		if skippingUpgrade { flow.skipUpgrade() }
	}
}
