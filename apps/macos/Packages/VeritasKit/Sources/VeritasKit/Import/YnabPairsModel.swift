import Foundation
import Observation
import VeritasCore

/// After a YNAB import: rows that look like the two halves of a transfer but
/// weren't paired (YNAB-7.4). Nothing is ticked, and a pair left alone stays two ordinary rows.
@MainActor
@Observable
public final class YnabPairsModel: Identifiable {
	public private(set) var pairs: [CsvTransferPair]
	public var selected: Set<String> = []
	public private(set) var problem: String?
	public private(set) var isApplying = false
	public private(set) var isFinished = false

	@ObservationIgnored private let workspace: WorkspaceModel

	public init(workspace: WorkspaceModel, pairs: [CsvTransferPair]) {
		self.workspace = workspace
		self.pairs = pairs
	}

	public nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }
	public var format: MoneyFormat { workspace.format }

	public static func key(_ pair: CsvTransferPair) -> String { "\(pair.first.transactionId)|\(pair.second.transactionId)" }

	public func toggle(_ pair: CsvTransferPair) {
		let key = Self.key(pair)
		if selected.contains(key) { selected.remove(key) } else { selected.insert(key) }
	}

	public var canMake: Bool { !selected.isEmpty && !isApplying && workspace.readOnly == nil }

	/// Links the ticked pairs, all or none. A failure keeps the list so the user can look again.
	public func makeSelected() async {
		guard canMake else { return }
		isApplying = true
		problem = nil
		defer { isApplying = false }
		let chosen = pairs.filter { selected.contains(Self.key($0)) }
		let command = Command.makeTransfers(pairs: chosen.map { TransferPairIds(first: $0.first.transactionId, second: $0.second.transactionId) })
		guard await workspace.perform(command, inline: { problem = $0 }) else { return }
		pairs.removeAll { selected.contains(Self.key($0)) }
		selected = []
		if pairs.isEmpty { isFinished = true }
	}

	public func makeOne(_ pair: CsvTransferPair) async {
		selected = [Self.key(pair)]
		await makeSelected()
	}

	public func finish() { isFinished = true }
}
