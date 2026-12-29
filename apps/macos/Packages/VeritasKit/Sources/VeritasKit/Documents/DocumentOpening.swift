import Foundation
import VeritasCore

/// What opening a `.veritas` file does, given the working copies on this Mac
/// (D85 section 1, Identity).
public enum OpenPlan: Hashable, Sendable {
	/// The bookmark resolves to this file and it carries the generation the
	/// working copy last saw.
	case resume(DocumentBinding)
	/// The same, but the file carries the pending generation: this Mac's own
	/// save landed before a crash could record it.
	case resumeLanded(DocumentBinding)
	/// The file moved on with saves from elsewhere, and the working copy has
	/// nothing unsaved: load the file afresh.
	case reload(replacing: DocumentBinding)
	/// The file and the working copy each hold saves the other never saw.
	case conflict(DocumentBinding)
	/// Another budget's file took this one's place, and the working copy holds
	/// changes no file has.
	case replaced(DocumentBinding)
	/// A Finder duplicate or restored backup of a budget this Mac has: it
	/// holds nothing the working copy hasn't seen.
	case copy(of: DocumentBinding)
	/// A file of a budget this Mac has, at another path, holding saves this
	/// Mac never saw.
	case diverged(from: DocumentBinding)
	case fresh
}

public enum DocumentOpening {
	/// `resolve` says where a binding's bookmark points now, `nil` when it
	/// no longer resolves. A budget a window already has open keeps its
	/// changes there, so another file under its name isn't held back for it.
	public static func plan(
		for url: URL,
		header: DocumentHeader,
		bindings: [DocumentBinding],
		isOpen: (DocumentBinding) -> Bool,
		resolve: (DocumentBinding) -> URL?
	) -> OpenPlan {
		let here = bindings.filter { binding in resolve(binding).map { sameFile($0, url) } ?? false }
		let saved = here.filter { $0.lastGeneration != nil }
		// First, since the other budget may be one this Mac knows, and closing
		// this one said that opening its name brings it back.
		if let unsaved = saved.first(where: { $0.hasUnsavedWork && $0.pendingGeneration != header.generation && !$0.isVersion(header) && !isOpen($0) }) {
			return .replaced(unsaved)
		}
		if let binding = here.first(where: { $0.lastGeneration == header.generation }) {
			return .resume(binding)
		}
		if let binding = here.first(where: { $0.pendingGeneration == header.generation }) {
			return .resumeLanded(binding)
		}
		if let binding = saved.first(where: { $0.isVersion(header) }), let last = binding.lastGeneration {
			let descends = header.lineage.contains(last)
			return descends && binding.closedCleanly && binding.stopped == nil ? .reload(replacing: binding) : .conflict(binding)
		}
		let others = bindings.filter { $0.budgetID == header.budgetId && !here.contains($0) }
		if let original = others.first(where: { $0.lastGeneration == header.generation || $0.hasSeen(header.generation) }) {
			return .copy(of: original)
		}
		if let other = others.first {
			return .diverged(from: other)
		}
		return .fresh
	}

	public static func sameFile(_ first: URL, _ second: URL) -> Bool {
		key(first) == key(second)
	}

	/// The same file on disk, whatever the path's spelling: a different case
	/// on a case-insensitive volume, or a hard link. Paths when either is missing.
	public static func sameItem(_ first: URL, _ second: URL) -> Bool {
		if sameFile(first, second) { return true }
		let key = URLResourceKey.fileResourceIdentifierKey
		guard let one = try? first.resourceValues(forKeys: [key]).fileResourceIdentifier,
			let other = try? second.resourceValues(forKeys: [key]).fileResourceIdentifier
		else { return false }
		return one.isEqual(other)
	}

	/// Only the folder is resolved: mid-swap, resolving the file itself can
	/// name the replacement directory it is passing through. A symlink is read
	/// to the file it names, for the same reason.
	static func key(_ url: URL) -> String {
		let file = linkTarget(url.standardizedFileURL)
		let folder = file.deletingLastPathComponent().resolvingSymlinksInPath()
		return folder.appending(path: file.lastPathComponent).path(percentEncoded: false)
	}

	private static func linkTarget(_ url: URL) -> URL {
		var file = url
		for _ in 0..<32 {
			guard let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: file.path(percentEncoded: false)) else { break }
			file = URL(filePath: destination, relativeTo: file.deletingLastPathComponent().resolvingSymlinksInPath()).standardizedFileURL
		}
		return file
	}
}
