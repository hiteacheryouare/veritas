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

	public enum Field: Equatable {
		case name(String)
		case description(String)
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
	@ObservationIgnored private var isSaving = false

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
		let (search, showsHidden) = (search, showsHidden)
		guard let list = await workspace.report({ try await $0.tagList(search: search, withHidden: showsHidden) }) else { return }
		let hidesEveryTag = if list.unfiltered == 0, !showsHidden { await count() ?? 0 > 0 } else { false }
		guard search == self.search, showsHidden == self.showsHidden else { return }
		self.hidesEveryTag = hidesEveryTag
		tags = list.tags
		unfiltered = Int(list.unfiltered)
		selection.formIntersection(list.tags.map(\.name))
		hasLoaded = true
	}

	// MARK: Selection

	public var selected: [String] { tags.map(\.name).filter(selection.contains) }
	public var hasSelectedAll: Bool { !tags.isEmpty && selection.count == tags.count }

	/// `extending` takes every row from the last one clicked, as a Shift-click does in Actual.
	public func toggle(_ name: String, extending: Bool = false) {
		let names = tags.map(\.name)
		if extending, let anchor, let from = names.firstIndex(of: anchor), let to = names.firstIndex(of: name) {
			selection.formUnion(names[min(from, to)...max(from, to)])
			return
		}
		selection.formSymmetricDifference([name])
		anchor = name
	}

	public func toggleAll() {
		selection = hasSelectedAll ? [] : Set(tags.map(\.name))
		anchor = nil
	}

	/// What a row's menu acts on: every selected tag when the row is one of them, or the row alone.
	public func targets(of name: String) -> [String] {
		selection.contains(name) ? selected : [name]
	}

	// MARK: Changes

	public func startAdding() {
		stopEditing()
		if draft == nil { draft = Draft() }
	}

	public func stopAdding() { draft = nil }

	/// The row empties and stays for the next one, as Actual's does.
	@discardableResult
	public func add() async -> Bool {
		guard let draft, !draft.name.isEmpty, !isSaving else { return false }
		isSaving = true
		defer { isSaving = false }
		let added = await workspace.perform(
			.addTag(tag: draft.name, color: draft.color, description: draft.description), inline: { draftProblem = $0 }
		)
		guard added else { return false }
		if self.draft != nil { self.draft = Draft() }
		await load()
		return true
	}

	public func edit(_ field: Field) {
		guard !isReadOnly, editing != field else { return }
		switch field {
		case .name(let name): text = name
		case .description(let name): text = tags.first { $0.name == name }?.description ?? ""
		}
		problem = nil
		editing = field
	}

	public func stopEditing() {
		editing = nil
		problem = nil
	}

	/// Saves what was typed in `field`. One that can't be saved stays open and says why.
	@discardableResult
	public func save(_ field: Field) async -> Bool {
		guard editing == field, !isSaving else { return false }
		isSaving = true
		defer { isSaving = false }
		let typed = text
		let saved: Bool
		switch field {
		case .name(let name):
			let wanted = typed.trimmingCharacters(in: .whitespacesAndNewlines)
			guard !wanted.isEmpty, wanted != name else {
				stopEditing()
				return true
			}
			saved = await workspace.perform(.renameTag(tag: name, name: wanted), inline: { problem = $0 })
			if saved, selection.remove(name) != nil { selection.insert(wanted) }
		case .description(let name):
			guard typed != tags.first(where: { $0.name == name })?.description ?? "" else {
				stopEditing()
				return true
			}
			saved = await workspace.perform(.setTagDescription(tag: name, description: typed), inline: { problem = $0 })
		}
		guard saved else { return false }
		if editing == field { stopEditing() }
		await load()
		return true
	}

	public func setHidden(_ names: [String], _ hidden: Bool) async {
		guard !names.isEmpty, await workspace.perform(.setTagsHidden(tags: names, hidden: hidden)) else { return }
		await load()
	}

	/// `saved` has the undo step that brings them back.
	public func delete(_ names: [String], saved: (Int) -> Void) async {
		guard !names.isEmpty, await workspace.perform(.deleteTags(tags: names)) else { return }
		let step = workspace.stepCount
		selection.subtract(names)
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

	public func showTransactions(_ name: String) {
		workspace.showTransactions(tagged: name)
	}

	public func colorModel(for name: String) -> TagColorModel {
		TagColorModel(workspace: workspace, tag: name)
	}

	public func draftColorModel() -> TagColorModel {
		TagColorModel(workspace: workspace, drafting: draft?.name ?? "", color: draft?.color) { [weak self] in self?.draft?.color = $0 }
	}
}
