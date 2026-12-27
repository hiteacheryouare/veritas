import Foundation
import Observation
import VeritasCore

/// The Tax screen's dialog: every envelope's bucket and every tag's meaning
/// (docs/finance/tax-buckets.md TAX-9, TAX-10), saved together as one undo step.
@MainActor
@Observable
public final class TaxSetupModel: Identifiable {
	public enum TagChoice: Hashable, Sendable {
		case notMapped
		case bucket(TaxBucket)
		case leaveOut
		/// A stored meaning Veritas doesn't know (TAX-3.6). Kept until the person picks another.
		case unknown
	}

	public struct Envelope: Identifiable, Hashable, Sendable {
		public let id: String
		public let name: String
		public let hidden: Bool
		/// The core's flag: archived envelopes say "Archived", which wins over "Hidden" (TAX-10).
		public let archived: Bool
		public let kind: CategoryKind
		public let saved: TaxBucket?
		/// A stored bucket Veritas doesn't know: shown as "Unknown bucket" until a pick replaces it.
		public let unknownBucket: Bool
		/// The core's TAX-9 flag: the saved bucket counts the other way from this envelope.
		public let countsOpposite: Bool
	}

	public struct Group: Identifiable, Hashable, Sendable {
		public let id: String
		public let name: String
		public let envelopes: [Envelope]
	}

	public struct Tag: Identifiable, Hashable, Sendable {
		public var id: String { name }
		public let name: String
		public let count: UInt64
		public let saved: TagChoice
	}

	private let workspace: WorkspaceModel
	public private(set) var groups: [Group] = []
	public private(set) var tags: [Tag] = []
	public private(set) var isLoaded = false
	public private(set) var failure: LoadFailure?
	public private(set) var isSaving = false
	/// Why the last save wrote nothing, such as the tag the core couldn't read.
	public private(set) var problem: String?
	private var buckets: [String: TaxBucket] = [:]
	private var picked: Set<String> = []
	private var meanings: [String: TagChoice] = [:]

	public init(workspace: WorkspaceModel) {
		self.workspace = workspace
	}

	public var isReadOnly: Bool { workspace.readOnly != nil }

	public func load() async {
		let month = BudgetScreenModel.currentMonth()
		let today = WorkspaceModel.today()
		let answer = await workspace.attempt { session in
			(try await session.taxSetup(), try await session.budgetMonth(month, today: today))
		}
		let setup: TaxSetup
		let sheet: BudgetMonth
		switch answer {
		case .success(let loaded): (setup, sheet) = loaded
		case .failure(let error):
			failure = LoadFailure(error, loading: .tax, after: failure)
			return
		case nil: return
		}
		failure = nil
		let saved = Dictionary(setup.categories.map { ($0.categoryId, $0) }, uniquingKeysWith: { first, _ in first })
		groups = sheet.groups.compactMap { group in
			let envelopes = group.envelopes.compactMap { row -> Envelope? in
				let hidden = row.hidden || group.hidden
				let line = saved[row.id]
				if hidden, line == nil { return nil }
				return Envelope(
					id: row.id, name: row.name, hidden: hidden, archived: line?.archived ?? false, kind: row.kind,
					saved: line?.bucket, unknownBucket: line?.unknownBucket ?? false, countsOpposite: line?.oppositeDirection ?? false
				)
			}
			return envelopes.isEmpty ? nil : Group(id: group.id, name: group.name, envelopes: envelopes)
		}
		let mapped = Dictionary(setup.tags.map { ($0.tag, Self.choice($0.meaning)) }, uniquingKeysWith: { first, _ in first })
		let used = workspace.tagDirectory.tags
		let usedNames = Set(used.map(\.name))
		tags = used.map { Tag(name: $0.name, count: $0.count, saved: mapped[$0.name] ?? .notMapped) }
			+ mapped.keys.filter { !usedNames.contains($0) }.sorted().map { Tag(name: $0, count: 0, saved: mapped[$0] ?? .notMapped) }
		buckets = Dictionary(uniqueKeysWithValues: groups.flatMap(\.envelopes).compactMap { envelope in envelope.saved.map { (envelope.id, $0) } })
		meanings = Dictionary(uniqueKeysWithValues: tags.map { ($0.name, $0.saved) })
		picked = []
		isLoaded = true
	}

	public func bucket(for envelope: Envelope) -> TaxBucket? {
		buckets[envelope.id]
	}

	/// An unknown bucket stays shown, and saved, until the person picks for that envelope.
	public func showsUnknownBucket(_ envelope: Envelope) -> Bool {
		envelope.unknownBucket && !picked.contains(envelope.id)
	}

	public func setBucket(_ bucket: TaxBucket?, for envelope: Envelope) {
		buckets[envelope.id] = bucket
		picked.insert(envelope.id)
	}

	public func meaning(for tag: Tag) -> TagChoice {
		meanings[tag.name] ?? tag.saved
	}

	public func setMeaning(_ meaning: TagChoice, for tag: Tag) {
		meanings[tag.name] = meaning
	}

	public var categoryChanges: [TaxBucketChange] {
		groups.flatMap(\.envelopes)
			.filter { bucket(for: $0) != $0.saved || ($0.unknownBucket && picked.contains($0.id)) }
			.map { TaxBucketChange(categoryId: $0.id, bucket: bucket(for: $0)) }
	}

	public var tagChanges: [TaxTagChange] {
		tags.compactMap { tag in
			let choice = meaning(for: tag)
			guard choice != tag.saved else { return nil }
			return switch choice {
			case .notMapped: TaxTagChange(tag: tag.name, meaning: nil)
			case .bucket(let bucket): TaxTagChange(tag: tag.name, meaning: .bucket(bucket: bucket))
			case .leaveOut: TaxTagChange(tag: tag.name, meaning: .exclude)
			case .unknown: nil
			}
		}
	}

	public var hasChanges: Bool {
		!categoryChanges.isEmpty || !tagChanges.isEmpty
	}

	/// Writes every change as one undo step, "Change Tax Buckets". Nothing changed is nothing written.
	public func save() async -> Bool {
		guard hasChanges else { return true }
		guard !isSaving else { return false }
		isSaving = true
		defer { isSaving = false }
		problem = nil
		return await workspace.perform(.setTaxBuckets(categories: categoryChanges, tags: tagChanges)) { problem = $0 }
	}

	private static func choice(_ meaning: TaxTagMeaning?) -> TagChoice {
		switch meaning {
		case .bucket(let bucket): .bucket(bucket)
		case .exclude: .leaveOut
		case nil: .unknown
		}
	}
}
