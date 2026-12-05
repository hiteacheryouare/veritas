import Foundation
import Observation
import VeritasCore

/// The `#tag` list under a notes field: what the core suggests for the word
/// before the caret, which row is highlighted, and what accepting one writes.
@MainActor
@Observable
public final class TagCompletionModel {
	public enum Item: Equatable, Sendable {
		case existing(TagSummary)
		case create(String)

		public var name: String {
			switch self {
			case .existing(let tag): tag.name
			case .create(let name): name
			}
		}
	}

	public private(set) var completion: TagCompletion?
	public private(set) var highlighted = 0
	@ObservationIgnored private let workspace: WorkspaceModel
	@ObservationIgnored private var generation = 0

	public init(workspace: WorkspaceModel) {
		self.workspace = workspace
	}

	public var items: [Item] {
		guard let completion else { return [] }
		return completion.matches.map(Item.existing) + (completion.create.map { [Item.create($0)] } ?? [])
	}

	public var isShowing: Bool { !items.isEmpty }

	/// The text or the caret changed. Only the latest answer lands.
	public func update(text: String, cursor: UInt32) async {
		generation += 1
		let mine = generation
		let found = await workspace.report { try await $0.suggestTags(text: text, cursor: cursor) }
		guard mine == generation else { return }
		completion = found ?? nil
		highlighted = 0
	}

	public func dismiss() {
		generation += 1
		completion = nil
		highlighted = 0
	}

	public func moveHighlight(by step: Int) {
		let count = items.count
		guard count > 0 else { return }
		highlighted = min(max(highlighted + step, 0), count - 1)
	}

	public func highlight(_ index: Int) {
		if items.indices.contains(index) { highlighted = index }
	}

	/// Writes the chosen tag into the text. A "create" row makes the tag first,
	/// as Actual's autocomplete does.
	public func accept(_ index: Int? = nil, in text: String) async -> TagEdit? {
		guard let completion, items.indices.contains(index ?? highlighted) else { return nil }
		let item = items[index ?? highlighted]
		if case .create(let name) = item {
			guard await workspace.perform(.createTag(tag: name)) else { return nil }
		}
		dismiss()
		return applyTagCompletion(text: text, rangeStart: completion.rangeStart, rangeEnd: completion.rangeEnd, tag: item.name)
	}
}
