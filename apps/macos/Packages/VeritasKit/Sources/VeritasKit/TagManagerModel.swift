import Foundation
import Observation
import VeritasCore

/// Settings › Tags: every row of Actual's tags table, as its tag page lists and edits them.
@MainActor
@Observable
public final class TagManagerModel {
	public struct Draft: Equatable {
		public var name = "" {
			didSet {
				let bare = name.filter { !$0.isWhitespace }
				if bare != name { name = bare }
			}
		}
		public var color: String?
		public var description = ""
	}

	/// A field open in a tag's row, by the tag's id.
	public enum Field: Equatable {
		case name(String)
		case description(String)

		var id: String {
			switch self {
			case .name(let id), .description(let id): id
			}
		}
	}

	/// The list is read again when one of these changes.
	public struct Reading: Hashable {
		let change: Int
		let search: String
		let showsHidden: Bool
	}

	public private(set) var tags: [ListedTag] = []
	public private(set) var unfiltered = 0
	public private(set) var hasLoaded = false
	/// Nothing is listed because every tag is hidden.
	public private(set) var hidesEveryTag = false
	/// The ids of the checked tags. Two names that only look alike are two tags.
	public private(set) var selection: Set<String> = []
	public var search = ""
	public var showsHidden: Bool {
		didSet { workspace.preferences.set(showsHidden, forKey: BudgetPreferences.showsHiddenTagsKey) }
	}
	public var draft: Draft? { didSet { if draft != oldValue { draftProblem = nil } } }
	public private(set) var draftProblem: String?
	public private(set) var editing: Field?
	public var text = "" { didSet { if text != oldValue { problem = nil } } }
	public private(set) var problem: String?
	private var discovery: (found: Int, change: Int)?

	@ObservationIgnored public let workspace: WorkspaceModel
	@ObservationIgnored private var anchor: String?
	@ObservationIgnored private var opened: (tag: ListedTag, document: URL?)?
	@ObservationIgnored private var isAdding = false
	@ObservationIgnored private var saving: (field: Field, task: Task<Bool, Never>)?
	@ObservationIgnored private var loads = 0
	@ObservationIgnored private var latestShown = 0

	/// A short list needs no search (design/layouts.md, Tags).
	private static let mostWithoutSearch = 10

	public init(workspace: WorkspaceModel) {
		self.workspace = workspace
		showsHidden = BudgetPreferences.bool(BudgetPreferences.showsHiddenTagsKey, defaults: workspace.preferences, default: false)
	}

	public var isReadOnly: Bool { workspace.readOnly != nil }
	public var offersSearch: Bool { unfiltered > Self.mostWithoutSearch || !search.isEmpty }
	public var reading: Reading { Reading(change: workspace.changeCount, search: search, showsHidden: showsHidden) }

	public func load() async {
		loads += 1
		let (load, search, showsHidden) = (loads, search, showsHidden)
		guard let list = await workspace.report({ try await $0.tagList(search: search, withHidden: showsHidden) }) else { return }
		let hidesEveryTag = if list.unfiltered == 0, !showsHidden { await count() ?? 0 > 0 } else { false }
		guard load > latestShown, search == self.search, showsHidden == self.showsHidden else { return }
		latestShown = load
		self.hidesEveryTag = hidesEveryTag
		tags = list.tags
		unfiltered = Int(list.unfiltered)
		selection.formIntersection(list.tags.map(\.id))
		hasLoaded = true
	}

	// MARK: Selection

	public var selected: [ListedTag] { tags.filter { selection.contains($0.id) } }
	public var hasSelectedAll: Bool { !tags.isEmpty && selection.count == tags.count }

	/// `extending` takes every row from the last one clicked, as a Shift-click does in Actual.
	public func toggle(_ id: String, extending: Bool = false) {
		let ids = tags.map(\.id)
		if extending, let anchor, let from = ids.firstIndex(of: anchor), let to = ids.firstIndex(of: id) {
			selection.formUnion(ids[min(from, to)...max(from, to)])
			return
		}
		selection.formSymmetricDifference([id])
		anchor = id
	}

	public func toggleAll() {
		selection = hasSelectedAll ? [] : Set(tags.map(\.id))
		anchor = nil
	}

	/// What a row's menu acts on: every selected tag when the row is one of them, or the row alone.
	public func targets(of tag: ListedTag) -> [ListedTag] {
		selection.contains(tag.id) ? selected : [tag]
	}

	// MARK: Changes

	public func startAdding() async {
		guard await commit() else { return }
		if draft == nil { draft = Draft() }
	}

	public func stopAdding() { draft = nil }

	/// The row empties and stays for the next one, as Actual's does.
	@discardableResult
	public func add() async -> Bool {
		guard let draft, !draft.name.isEmpty, !isAdding else { return false }
		isAdding = true
		defer { isAdding = false }
		let added = await workspace.perform(
			.addTag(tag: draft.name, color: draft.color, description: draft.description), inline: { draftProblem = $0 }
		)
		guard added else { return false }
		if self.draft != nil { self.draft = Draft() }
		await load()
		return true
	}

	/// Saves the field that's open first. One that can't be saved stays open instead.
	public func edit(_ field: Field) async {
		guard !isReadOnly, editing != field, await commit(), let tag = tag(field.id) else { return }
		switch field {
		case .name: text = tag.name
		case .description: text = tag.description ?? ""
		}
		problem = nil
		opened = (tag, workspace.overview?.document)
		editing = field
	}

	/// Saves the open field, if there is one. `false` when it's still open. One whose row is gone has nowhere to stay.
	private func commit() async -> Bool {
		guard let field = editing else { return true }
		if await save(field) { return true }
		if editing == field, tag(field.id) == nil { stopEditing() }
		return editing == nil
	}

	private func tag(_ id: String) -> ListedTag? { tags.first { $0.id == id } }

	/// The tag as it's listed now, since saving the open field may have renamed it.
	private func current(_ tag: ListedTag) -> ListedTag { self.tag(tag.id) ?? tag }

	public func stopEditing() {
		editing = nil
		problem = nil
	}

	/// Saves what was typed in `field`. One that can't be saved stays open and says why.
	@discardableResult
	public func save(_ field: Field) async -> Bool {
		while let running = saving {
			let saved = await running.task.value
			if running.field == field { return saved }
		}
		guard editing == field, let opened, opened.document == workspace.overview?.document else { return false }
		let tag = current(opened.tag)
		let task = Task {
			defer { saving = nil }
			return await write(field, of: tag)
		}
		saving = (field, task)
		return await task.value
	}

	private func write(_ field: Field, of tag: ListedTag) async -> Bool {
		let typed = text
		let command: Command
		switch field {
		case .name:
			let wanted = typed.trimmingCharacters(in: .whitespacesAndNewlines)
			guard !wanted.isEmpty, wanted != tag.name else {
				stopEditing()
				return true
			}
			command = .renameTag(tag: tag.name, name: wanted)
		case .description:
			guard typed != tag.description ?? "" else {
				stopEditing()
				return true
			}
			command = .setTagDescription(tag: tag.name, description: typed)
		}
		guard await workspace.perform(command, inline: { problem = $0 }) else { return false }
		if editing == field { stopEditing() }
		await load()
		return true
	}

	public func setHidden(_ tags: [ListedTag], _ hidden: Bool) async {
		guard !tags.isEmpty, await commit() else { return }
		guard await workspace.perform(.setTagsHidden(tags: tags.map { current($0).name }, hidden: hidden)) else { return }
		await load()
	}

	/// `saved` has the undo step that brings them back.
	public func delete(_ tags: [ListedTag], saved: (Int) -> Void) async {
		let ids = Set(tags.map(\.id))
		if let editing, ids.contains(editing.id) { stopEditing() }
		guard !tags.isEmpty, await commit(), await workspace.perform(.deleteTags(tags: tags.map(\.name))) else { return }
		let step = workspace.stepCount
		selection.subtract(ids)
		saved(step)
		await load()
	}

	/// How many tags the notes had that the list didn't, until something else changes.
	public var found: Int? {
		guard let discovery, discovery.change == workspace.changeCount else { return nil }
		return discovery.found
	}

	@discardableResult
	public func discover() async -> Int? {
		guard let before = await count(), await workspace.perform(.discoverTags), let after = await count() else { return nil }
		discovery = (after - before, workspace.changeCount)
		await load()
		return after - before
	}

	private func count() async -> Int? {
		await workspace.report { try await $0.tagList(search: "", withHidden: true) }.map { Int($0.unfiltered) }
	}

	public func showTransactions(_ tag: ListedTag) async {
		guard await commit() else { return }
		workspace.showTransactions(tagged: current(tag).name)
	}

	public func colorModel(for tag: ListedTag) -> TagColorModel {
		TagColorModel(workspace: workspace, tag: tag.name, color: tag.color)
	}

	public func draftColorModel() -> TagColorModel {
		TagColorModel(workspace: workspace, drafting: draft?.name ?? "", color: draft?.color) { [weak self] in self?.draft?.color = $0 }
	}
}
