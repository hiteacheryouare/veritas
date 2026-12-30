import Foundation
import Observation
import VeritasCore

/// A tag's color while it's being picked or typed. The core says whether it can read what was typed.
@MainActor
@Observable
public final class TagColorModel: Identifiable {
	public let tag: String
	public let current: String?
	public var hex: String { didSet { if hex != oldValue { problem = nil } } }
	public private(set) var problem: String?
	private var isSaving = false
	private var isDone = false
	@ObservationIgnored private let workspace: WorkspaceModel
	@ObservationIgnored private let document: URL?

	public init(workspace: WorkspaceModel, tag: String) {
		self.workspace = workspace
		self.tag = tag
		current = workspace.tagDirectory.color(of: tag)
		hex = current ?? ""
		document = workspace.overview?.document
	}

	/// The color the tag's chip shows: what's typed once it's a color, or the one it has.
	public var shown: String? {
		let typed = hex.trimmingCharacters(in: .whitespaces)
		return TagColor.components(typed) == nil ? current : typed
	}

	/// Saves `color`, where `nil` is the theme's. `false` keeps the picker open.
	public func save(_ color: String?) async -> Bool {
		guard !isSaving, !isDone else { return false }
		isSaving = true
		defer { isSaving = false }
		problem = nil
		isDone = await workspace.perform(.setTagColor(tag: tag, color: color), inline: { problem = $0 })
		return isDone
	}

	/// Leaves without saving what was typed.
	public func cancel() { isDone = true }

	/// The picker went away some other way, such as a click outside. A color still in the field is saved, and anything else is let go.
	public func leave() async {
		guard hex != current ?? "", document != nil, workspace.overview?.document == document else { return }
		_ = await save(hex)
	}
}
