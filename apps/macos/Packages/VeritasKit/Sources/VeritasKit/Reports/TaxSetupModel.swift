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
		public let kind: CategoryKind
		public let saved: TaxBucket?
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
	private var buckets: [String: TaxBucket] = [:]
	private var meanings: [String: TagChoice] = [:]

	public init(workspace: WorkspaceModel) {
		self.workspace = workspace
	}

	public var isReadOnly: Bool { workspace.readOnly != nil }

	public func load() async {
		guard let setup = await workspace.taxSetup(),
		      let sheet = await workspace.budgetMonth(BudgetScreenModel.currentMonth()) else { return }
		let saved = Dictionary(setup.categories.map { ($0.categoryId, $0) }, uniquingKeysWith: { first, _ in first })
		groups = sheet.groups.compactMap { group in
			let envelopes = group.envelopes.compactMap { row -> Envelope? in
				let hidden = row.hidden || group.hidden
				let line = saved[row.id]
				if hidden, line?.bucket == nil { return nil }
				return Envelope(id: row.id, name: row.name, hidden: hidden, kind: row.kind, saved: line?.bucket, countsOpposite: line?.oppositeDirection ?? false)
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
		isLoaded = true
	}

	public func bucket(for envelope: Envelope) -> TaxBucket? {
		buckets[envelope.id]
	}

	public func setBucket(_ bucket: TaxBucket?, for envelope: Envelope) {
		buckets[envelope.id] = bucket
	}

	public func meaning(for tag: Tag) -> TagChoice {
		meanings[tag.name] ?? tag.saved
	}

	public func setMeaning(_ meaning: TagChoice, for tag: Tag) {
		meanings[tag.name] = meaning
	}

	public var categoryChanges: [TaxBucketChange] {
		groups.flatMap(\.envelopes)
			.filter { bucket(for: $0) != $0.saved }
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
		return await workspace.perform(.setTaxBuckets(categories: categoryChanges, tags: tagChanges))
	}

	private static func choice(_ meaning: TaxTagMeaning?) -> TagChoice {
		switch meaning {
		case .bucket(let bucket): .bucket(bucket)
		case .exclude: .leaveOut
		case nil: .unknown
		}
	}
}
