import Foundation
import Observation
import VeritasCore

/// The confirmation sheet after a gross paycheck is added (TB-12.5): the
/// offer the core made, and the one command it sends when the user presses
/// Assign. Not now writes nothing and is not remembered (TB-12.6).
@MainActor
@Observable
public final class WithholdingModel: Identifiable {
	public let id = UUID()
	public let transactionID: String
	public let offer: WithholdingOffer
	@ObservationIgnored let workspace: WorkspaceModel
	@ObservationIgnored private var sent = false

	init(workspace: WorkspaceModel, transactionID: String, offer: WithholdingOffer) {
		self.workspace = workspace
		self.transactionID = transactionID
		self.offer = offer
	}

	public var format: MoneyFormat { workspace.format }
	public var title: String { WithholdingWords.title(offer, format: format) }
	public var toBudgetAfter: String { WithholdingWords.toBudgetAfter(offer, format: format) }
	public var notice: String? { WithholdingWords.notice(offer) }

	/// Sends the command once per offer: a second call would plan again from
	/// the sheet and could cover overspending from before the paycheck (TB-12.10).
	public func assign() async {
		guard !sent else { return }
		sent = true
		await workspace.assignWithholding(self)
	}

	public func decline() {
		workspace.withholding = nil
	}
}
