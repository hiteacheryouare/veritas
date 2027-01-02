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
	@ObservationIgnored private let choose: ((String?) -> Void)?

	public convenience init(workspace: WorkspaceModel, tag: String) {
		self.init(workspace: workspace, tag: tag, color: workspace.tagDirectory.color(of: tag))
	}

	public init(workspace: WorkspaceModel, tag: String, color: String?) {
		self.workspace = workspace
		self.tag = tag
		current = color
		hex = color ?? ""
		document = workspace.overview?.document
		choose = nil
	}

	/// The color of a tag that isn't added yet, which `choose` takes.
	public init(workspace: WorkspaceModel, drafting name: String, color: String?, choose: @escaping (String?) -> Void) {
		self.workspace = workspace
		tag = name
		current = color
		hex = color ?? ""
		document = workspace.overview?.document
		self.choose = choose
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
		if let choose {
			do {
				if let color { try checkTagColor(color: color) }
				choose(color)
				isDone = true
			} catch {
				workspace.show(error, saved: false) { problem = $0 }
			}
			return isDone
		}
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
