import Foundation
import Observation
import VeritasCore

/// ST-11: how Veritas counts one account, and a way to change it. A change is
/// one undo step ("Set Account Type") and updates the reports at once.
@MainActor
@Observable
public final class AccountTypeModel: Identifiable {
	public let accountID: String
	public private(set) var info: AccountTypeInfo?
	public private(set) var problem: String?

	/// Why the figures on this page couldn't be read, until a read works.
	public private(set) var failure: LoadFailure?

	@ObservationIgnored private let workspace: WorkspaceModel
	@ObservationIgnored private let today: String

	public init(workspace: WorkspaceModel, accountID: String, today: String = WorkspaceModel.today()) {
		self.workspace = workspace
		self.accountID = accountID
		self.today = today
	}

	public nonisolated var id: String { accountID }
	public var isReadOnly: Bool { workspace.readOnly != nil }
	public var format: MoneyFormat { workspace.format }

	public func load() async {
		let id = accountID
		let today = today
		switch await workspace.attempt({ try await $0.accountType(id, today: today) }) {
		case .success(let found):
			info = found
			failure = nil
		case .failure(let error): failure = LoadFailure(error, loading: .options, after: failure)
		case nil: break
		}
	}

	/// ST-11.10.4: choosing the label already selected changes nothing. Any
	/// other choice pins the account's side with its type, one undo step.
	public func choose(_ choice: AccountLabelChoice) async {
		guard let info, info.label != choice.code else { return }
		problem = nil
		let done = await workspace.perform(.setAccountType(accountId: accountID, label: choice.code), inline: { problem = $0 })
		if done { await load() }
	}
}
