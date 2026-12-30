import Observation
import VeritasCore

/// Deleting an envelope and moving its history to another one.
@MainActor
@Observable
public final class DeleteMovingModel {
	public let envelope: EnvelopeRow
	private var taxBucket: String?
	public var destination: String?
	private var read: (id: String, bucket: String?)?
	@ObservationIgnored private let screen: BudgetScreenModel
	@ObservationIgnored private let newestRead: NewestRead
	@ObservationIgnored private var isDeleting = false

	public init(screen: BudgetScreenModel, envelope: EnvelopeRow, taxBucket: String?) {
		self.screen = screen
		newestRead = NewestRead(screen.workspace)
		self.envelope = envelope
		self.taxBucket = taxBucket
	}

	public var destinations: [EnvelopeRow] { screen.spendingEnvelopes.filter { $0.id != envelope.id } }

	/// What the move does to a tax category.
	public var taxWarning: String? {
		guard let read, read.id == destination, let target = destinations.first(where: { $0.id == read.id }) else { return nil }
		return TaxBuckets.mergeWarning(source: envelope.name, sourceBucket: taxBucket, target: target.name, targetBucket: read.bucket)
	}

	public var linesToRead: LinesToRead { LinesToRead(warnings: ["tax": taxWarning]) }

	public func refresh() async {
		guard let destination else { return }
		await newestRead { isOvertaken in
			let own = await self.screen.workspace.categoryHistory(self.envelope.id)
			let history = own == nil ? nil : await self.screen.workspace.categoryHistory(destination)
			guard !isOvertaken() else { return }
			self.taxBucket = own?.taxBucket ?? self.taxBucket
			self.read = history.map { (destination, $0.taxBucket) }
		}
	}

	/// `read` is what was on screen when they pressed Delete.
	public func delete(having read: LinesToRead) async -> Bool {
		guard !isDeleting else { return false }
		isDeleting = true
		defer { isDeleting = false }
		let checked = await screen.workspace.checked({ destination }, by: refresh)
		// One that couldn't be read has said so.
		guard let destination = checked, self.read?.id == destination, !linesToRead.hasNew(since: read) else { return false }
		return await screen.delete(envelope.id, movingHistoryTo: destination)
	}
}
