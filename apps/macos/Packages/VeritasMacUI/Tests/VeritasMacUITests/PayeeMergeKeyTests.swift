import AppKit
import SwiftUI
import Testing
import VeritasCore
@testable import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// "Merge into which payee?" lists one Keep button per selected payee, so no single
/// one is the answer. Return and Esc must merge nothing, and must leave the Payees
/// dialog under the confirm open with the selection as it was.
@MainActor
@Suite(.serialized)
struct PayeeMergeKeyTests {
	@Test(arguments: [TakeoverWindow.Key.return, .escape])
	func aKeyInTheMergeConfirmMergesNoPayee(_ key: TakeoverWindow.Key) async throws {
		try await withAllFeaturesBudget { workspace in
			let model = PayeesModel(workspace: workspace)
			await model.load()
			let chosen = Array(model.payees.filter { $0.transferAccountId == nil && $0.transactions > 0 }.prefix(3))
			try #require(chosen.count == 3, "three payees with transactions to merge")
			model.selection = Set(chosen.map(\.id))
			let before = model.payees.map(\.id)

			let window = TakeoverWindow(size: CGSize(width: 1100, height: 760)) {
				PresentedOnce(size: .large) { PayeesSheet(model: model, merging: true) }
			}
			defer { window.close() }
			try #require(await window.until { window.center.entries.count == 2 }, "the merge confirm is up over Payees")
			await window.settle(0.4)

			await window.press(key)

			#expect(await window.until { window.center.entries.count == 1 }, "the confirm closes and Payees stays")
			await window.settle(0.5)
			await model.load()
			#expect(model.payees.map(\.id) == before, "every chosen payee is still there: \(chosen.map(\.name))")
			#expect(model.selection == Set(chosen.map(\.id)), "the selection is as it was")
		}
	}
}
